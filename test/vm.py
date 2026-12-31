#!/usr/bin/env python3
"""Starts the image in virtual machines with Secure Boot and a TPM, and checks what the server
relies on. "./build.sh test" makes the disks and runs this.

    vm.py DIRECTORY [TEST...]

DIRECTORY holds encrypted.raw, published.raw, plain-root.raw, fake.raw, new.oci, other-kernel.oci,
key and passphrase. The console of every machine is kept there as TEST.log.
"""
import concurrent.futures
import contextlib
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import threading
import time
import tomllib
import urllib.request
from pathlib import Path

WORK = Path(sys.argv[1])
PASSPHRASE = (WORK / "passphrase").read_text()
FIRMWARE = Path("/usr/share/edk2/ovmf")
MEMORY = 2048  # MB per machine

PROMPT = "enter passphrase for disk"
HALTED = "System halted"


class Failed(Exception):
    pass


def check(condition, message):
    if not condition:
        raise Failed(message)


class Machine:
    """A machine with its own disk, TPM and firmware settings, optionally copied from another."""

    ports = iter(range(2300, 2400))

    def __init__(self, name, disk=None, copy_of=None, extra_disk=None):
        self.name, self.extra_disk = name, extra_disk
        self.dir = WORK / name
        self.dir.mkdir()
        self.port = next(self.ports)
        self.process = None
        self.console = ""
        self.boot_id = ""
        if copy_of:
            disk, disk_format = copy_of.dir / "disk.qcow2", "qcow2"
            shutil.copytree(copy_of.dir / "tpm", self.dir / "tpm")
            shutil.copy(copy_of.dir / "firmware.qcow2", self.dir)
        else:
            disk, disk_format = WORK / disk, "raw"
            (self.dir / "tpm").mkdir()
            subprocess.run(["swtpm_setup", "--tpm2", "--tpmstate", self.dir / "tpm",
                            "--logfile", self.dir / "tpm.log"], check=True, capture_output=True)
            shutil.copy(FIRMWARE / "OVMF_VARS_4M.secboot.qcow2", self.dir / "firmware.qcow2")
        subprocess.run(["qemu-img", "create", "-q", "-f", "qcow2", "-b", disk.resolve(),
                        "-F", disk_format, self.dir / "disk.qcow2"], check=True)

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.power_cut()

    def power_on(self):
        for name in "tpm.sock", "serial.sock":
            (self.dir / name).unlink(missing_ok=True)
        subprocess.run(["swtpm", "socket", "--tpm2", "--tpmstate", f"dir={self.dir}/tpm", "--ctrl",
                        f"type=unixio,path={self.dir}/tpm.sock", "--terminate", "--daemon"], check=True)
        drives = [("disk.qcow2", "qcow2", self.dir / "disk.qcow2")]
        if self.extra_disk:
            drives.append(("extra", "raw", self.extra_disk))
        command = [
            "qemu-system-x86_64", "-machine", "q35,smm=on,accel=kvm", "-cpu", "host", "-smp", "2",
            "-m", str(MEMORY), "-display", "none", "-monitor", "none",
            "-global", "driver=cfi.pflash01,property=secure,value=on",
            "-drive", f"if=pflash,format=qcow2,readonly=on,file={FIRMWARE}/OVMF_CODE_4M.secboot.qcow2",
            "-drive", f"if=pflash,format=qcow2,file={self.dir}/firmware.qcow2",
            "-chardev", f"socket,id=tpm,path={self.dir}/tpm.sock",
            "-tpmdev", "emulator,id=tpm0,chardev=tpm", "-device", "tpm-crb,tpmdev=tpm0",
            "-chardev", f"socket,id=serial,path={self.dir}/serial.sock,server=on,wait=off",
            "-serial", "chardev:serial",
            "-nic", f"user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:{self.port}-:22,"
                    f"hostfwd=tcp:127.0.0.1:{self.port + 100}-:80",
            "-device", "virtio-rng-pci",
        ]
        for i, (name, disk_format, file) in enumerate(drives):
            command += ["-drive", f"file={file},format={disk_format},if=none,id=d{i},cache=unsafe,discard=unmap",
                        "-device", f"nvme,drive=d{i},serial=TEST{i},bootindex={i + 1}"]
        self.process = subprocess.Popen(command)
        self.serial = socket.socket(socket.AF_UNIX)
        for _ in range(100):
            with contextlib.suppress(FileNotFoundError, ConnectionRefusedError):
                self.serial.connect(str(self.dir / "serial.sock"))
                break
            check(self.process.poll() is None, "the virtual machine did not start")
            time.sleep(0.1)
        self.this_boot = len(self.console)
        threading.Thread(target=self.read_console, daemon=True).start()

    def power_cut(self):
        if self.process:
            self.process.kill()
            self.process.wait()
            self.process = None
            time.sleep(1)  # the TPM emulator stops by itself

    def power_off(self):
        self.ssh("systemctl poweroff", check_result=False)
        with contextlib.suppress(subprocess.TimeoutExpired):
            self.process.wait(90)
        check(self.process.poll() is not None, "the machine does not turn off")
        self.power_cut()

    def read_console(self):
        with open(WORK / f"{self.name}.log", "ab") as log, contextlib.suppress(OSError):
            while data := self.serial.recv(65536):
                log.write(data)
                log.flush()
                self.console += data.decode(errors="replace")

    def shown(self, text):
        """Whether the console showed this since the last restart."""
        return text in self.console[self.this_boot:]

    def wait_for(self, text, timeout=60, unexpected=()):
        end = time.monotonic() + timeout
        while not self.shown(text):
            for other in unexpected:
                check(not self.shown(other), f'the console showed "{other}" instead of "{text}"')
            check(time.monotonic() < end, f'the console did not show "{text}" within {timeout} s')
            time.sleep(0.05)

    def type(self, text):
        for c in text:  # the firmware loses characters when they come all at once
            self.serial.sendall(c.encode())
            time.sleep(0.02)

    def ssh(self, command, stdin=None, timeout=300, check_result=True):
        result = subprocess.run(
            ["ssh", "-q", "-i", WORK / "key", "-p", str(self.port), "-o", "IdentitiesOnly=yes",
             "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-o", "StrictHostKeyChecking=no",
             "-o", "UserKnownHostsFile=/dev/null", "root@127.0.0.1", command],
            stdin=stdin or subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, timeout=timeout)
        if check_result:
            check(result.returncode == 0, f"{command!r} failed: {result.stdout.strip()[-800:]}")
        return result.stdout.strip()

    def ssh_until(self, command, end):
        """Repeats a command until it succeeds."""
        while True:
            try:
                return self.ssh(command)
            except Failed:
                if time.monotonic() > end:
                    raise
            time.sleep(3)

    def wait_until_up(self, passphrase=False, timeout=240):
        """Waits until the system has started. Fails if the disk needs the passphrase and that is
        not expected, or the other way around."""
        end = time.monotonic() + timeout
        typed = False
        while True:
            if self.shown(PROMPT) and not typed:
                check(passphrase, "it asked for the passphrase")
                self.type(PASSPHRASE + "\r")
                typed = True
            check(not self.shown(HALTED), "it halted")
            with contextlib.suppress(subprocess.TimeoutExpired):
                boot_id = self.ssh("cat /proc/sys/kernel/random/boot_id", timeout=8, check_result=False)
                if re.fullmatch("[0-9a-f-]{36}", boot_id) and boot_id != self.boot_id:
                    break
            check(time.monotonic() < end, f"it did not start within {timeout} s")
            time.sleep(0.5)
        self.boot_id = boot_id
        check(typed == passphrase, "it did not ask for the passphrase")
        self.ssh("systemctl is-system-running --wait", check_result=False)  # until every unit has started

    def restart(self):
        self.this_boot = len(self.console)
        self.ssh("systemctl reboot", check_result=False)

    def restart_with(self, options):
        """Restarts, and adds kernel options in the editor of the GRUB menu."""
        self.restart()
        self.wait_for("executed automatically", 120)
        self.type("e")
        self.wait_for("Ctrl-x")
        self.type("\x0e\x0e\x0e\x05 " + options)  # three lines down, end of the line
        time.sleep(0.5)
        self.type("\x18")

    def healthy(self):
        failed = self.ssh("systemctl --failed --no-legend --plain")
        check(not failed, f"failed units: {failed}")
        check(self.ssh("getenforce") == "Enforcing", "SELinux is not enforcing")
        self.ssh("systemctl is-active crio k0scontroller")
        # Without a network plugin the node never becomes ready, but the kubelet does register it.
        self.ssh_until("k0s kubectl get --raw /readyz && k0s kubectl get node snake", time.monotonic() + 240)

        used = self.ssh("cat /proc/cmdline").split()
        files = self.ssh("cd /usr/lib/bootc/kargs.d; for f in *.toml; do cat $f; echo '#next'; done")
        for text in files.split("#next"):
            for option in tomllib.loads(text).get("kargs", []):
                check(option in used, f"the kernel option {option} is missing")

    def tpm_unlock_log(self):
        self.ssh("systemctl is-active tpm-unlock")
        return self.ssh("journalctl -b -u tpm-unlock -o cat")

    def enrolled(self):
        """The TPM can unlock the disk at the next start, and refuses until then."""
        self.tpm_unlock_log()
        slots = self.ssh("systemd-cryptenroll $(blkid -t TYPE=crypto_LUKS -o device)")
        check(slots.count("tpm2") == 1, f"expected one TPM slot:\n{slots}")
        check(re.search("[1-9A-Fa-f]", self.ssh("cat /sys/class/tpm/tpm0/pcr-sha256/11")),
              "PCR 11 is zero, so the TPM is not locked")

    def switch_to(self, archive):
        with open(WORK / archive, "rb") as f:
            self.ssh(f"cat > /var/tmp/{archive}", stdin=f)
        self.ssh(f"bootc switch --transport oci-archive /var/tmp/{archive} && rm /var/tmp/{archive}", timeout=900)

    def booted(self):
        status = json.loads(self.ssh("bootc status --format json"))
        return status["status"]["booted"]["image"]["image"]["image"]


def start(machine):
    """A new install asks for the passphrase once. After that it starts by itself, also after a
    power cut, and the TPM does not give the key to root on the running system."""
    machine.power_on()
    machine.wait_until_up(passphrase=True)
    machine.healthy()
    machine.enrolled()

    machine.restart()
    machine.wait_until_up()
    machine.enrolled()

    machine.power_cut()
    machine.power_on()
    machine.wait_until_up()
    machine.healthy()

    # A copy of the start of the disk is enough to ask the TPM for the key.
    machine.ssh("dd if=$(blkid -t TYPE=crypto_LUKS -o device) of=/var/tmp/copy bs=1M count=32 status=none"
                " && truncate -s 64M /var/tmp/copy"
                " && cryptsetup open --test-passphrase --key-file /var/lib/tpm-unlock/key /var/tmp/copy")
    answer = machine.ssh("/usr/lib/systemd/systemd-cryptsetup attach copy /var/tmp/copy none"
                         " tpm2-device=/dev/tpmrm0,headless 2>&1; ls /dev/mapper; rm /var/tmp/copy")
    check("TPM policy does not match" in answer and "copy" not in answer.splitlines(),
          f"the TPM did not refuse the key: {answer}")
    machine.power_off()


def upgrade(machine):
    """Upgrades from the published image to the new one, to another kernel, and back. The disk
    unlocks by itself every time."""
    machine.power_on()
    machine.wait_until_up(passphrase=True)
    machine.enrolled()

    machine.switch_to("new.oci")
    machine.restart()
    machine.wait_until_up()
    check(machine.booted().endswith("new.oci"), "it did not start the new image")
    machine.healthy()
    machine.enrolled()
    kernel = machine.ssh("uname -r")

    # The published image rarely has a different kernel, and that is what is hardest to predict.
    machine.switch_to("other-kernel.oci")
    machine.restart()
    machine.wait_until_up()
    check(machine.ssh("uname -r") != kernel, "it did not start the other kernel")
    machine.enrolled()

    machine.ssh("bootc rollback")
    machine.restart()
    machine.wait_until_up()
    check(machine.ssh("uname -r") == kernel, "it did not go back to the previous image")
    machine.healthy()


def plain_root(machine):
    """An install from before / was encrypted keeps working, without the TPM."""
    machine.power_on()
    machine.wait_until_up(passphrase=True)
    machine.healthy()
    for unit in "tpm-unlock", "check-volumes":
        check(machine.ssh(f"systemctl show -P ConditionResult {unit}") == "no", f"{unit} ran")


def changed_options(machine):
    """Options added in GRUB need the passphrase every time, and do not stay behind in the TPM."""
    machine.power_on()
    machine.wait_until_up()
    for _ in range(2):
        machine.restart_with("skip_tpm_lock")
        machine.wait_until_up(passphrase=True)
        check("skip_tpm_lock" in machine.ssh("cat /proc/cmdline"), "the option was not added")
        check("not enrolled" in machine.tpm_unlock_log(), "the changed options were enrolled")
    machine.restart()
    machine.wait_until_up()

    machine.restart_with("init=/usr/bin/bash")
    machine.wait_for(PROMPT, 90, unexpected=["bash-5"])


def fake_root(machine):
    """A second disk with a / of the same name gets in first. The server halts instead of using it."""
    machine.power_on()
    machine.wait_for("/sysroot is not on the encrypted disk", 120)
    machine.wait_for(HALTED, 60)


def foreign_data(machine):
    """The server halts if /data comes from another disk."""
    machine.power_on()
    machine.wait_until_up()
    disk = "/dev/disk/by-id/nvme-QEMU_NVMe_Ctrl_TEST1"
    machine.ssh(f"mkfs.xfs -q {disk} && sed -i 's#^/dev/mapper/fedora-data#{disk}#' /etc/fstab")
    machine.restart()
    machine.wait_for("/data is not on the encrypted disk", 120)
    machine.wait_for(HALTED, 120)  # the message stays up for a minute first


def cilium(machine):
    """Pods get a network from the server's Cilium settings, which depend on the kernel more than
    anything else here. Also after a restart."""
    machine.power_on()
    machine.wait_until_up()
    machine.healthy()

    device = machine.ssh("cd /sys/class/net; ls -d e*")
    chart = machine.dir / "cilium"
    shutil.copytree(Path(__file__).parent / "cilium", chart)
    for wait in 10, 30, 60, None:  # the download is not what is being tested
        download = subprocess.run(["helm", "dependency", "update", chart], capture_output=True, text=True)
        if download.returncode == 0 or not wait:
            break
        time.sleep(wait)
    check(download.returncode == 0, f"cannot download Cilium: {download.stderr}")
    manifest = machine.dir / "cilium.yaml"
    with open(manifest, "w") as f:
        subprocess.run(["helm", "template", "cilium", chart, "--namespace", "kube-system",
                        "--set", f"cilium.devices={device}",
                        "--set", "cilium.k8sServiceHost=10.0.2.15"],  # what QEMU gives every machine
                       stdout=f, check=True)
    for file in manifest, chart / "apps.yaml":
        with open(file) as f:
            machine.ssh("k0s kubectl apply --server-side -f - 2>&1", stdin=f)

    for timeout in 900, 300:  # the first time includes downloading the images
        end = time.monotonic() + timeout
        in_pod = "k0s kubectl exec client -- curl -sSf --max-time 5"
        web = "$(k0s kubectl get pod web -o jsonpath={.status.podIP})"
        machine.ssh_until(f"{in_pod} http://{web}:8080/hostname", end)
        machine.ssh_until(f"{in_pod} http://web/hostname", end)
        machine.ssh_until(f"{in_pod} -o /dev/null https://quay.io", end)
        # From outside, through a port of the server.
        with urllib.request.urlopen(f"http://127.0.0.1:{machine.port + 100}/hostname", timeout=10) as answer:
            check(answer.read() == b"web", "a pod cannot be reached from outside")
        machine.healthy()
        if timeout == 900:
            machine.restart()
            machine.wait_until_up()


def run(test, **options):
    began = time.monotonic()
    error = None
    with Machine(test.__name__, **options) as machine:
        try:
            test(machine)
        except (Failed, subprocess.SubprocessError, OSError) as e:
            error = e
            console = machine.console[-4000:]
    print(f"{'FAILED' if error else 'ok':7}{test.__name__} ({time.monotonic() - began:.0f} s)", flush=True)
    if error:
        text = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", console)
        lines = [line for line in re.split(r"[\r\n]+", text) if line.strip()]
        print(f"  {error}\n  The end of its console:", *lines[-40:], sep="\n    ", flush=True)
    return machine, not error


def main():
    empty = WORK / "empty.raw"
    with open(empty, "wb") as f:
        f.truncate(1 << 30)
    first = {
        start: {"disk": "encrypted.raw"},
        upgrade: {"disk": "published.raw"},
        plain_root: {"disk": "plain-root.raw"},
    }
    # These begin with copies of the machine that "start" leaves behind.
    after_start = {
        changed_options: {},
        fake_root: {"extra_disk": WORK / "fake.raw"},
        foreign_data: {"extra_disk": empty},
        cilium: {},
    }
    if wanted := sys.argv[2:]:
        first = {t: o for t, o in first.items() if t.__name__ in wanted}
        after_start = {t: o for t, o in after_start.items() if t.__name__ in wanted}
        if after_start:
            first[start] = {"disk": "encrypted.raw"}

    available = int(re.search(r"MemAvailable: +(\d+)", Path("/proc/meminfo").read_text())[1]) // 1024
    at_once = max(1, min(os.cpu_count(), (available - 500) // (MEMORY + 300)))
    print(f"Running up to {at_once} machines at a time", flush=True)
    good = True
    with concurrent.futures.ThreadPoolExecutor(at_once) as pool:
        running = {pool.submit(run, test, **options): test for test, options in first.items()}
        while running:
            done, _ = concurrent.futures.wait(running, return_when=concurrent.futures.FIRST_COMPLETED)
            for future in done:
                machine, passed = future.result()
                good = good and passed
                if running.pop(future) is start:
                    if passed:
                        running |= {pool.submit(run, test, copy_of=machine, **options): test
                                    for test, options in after_start.items()}
                    elif after_start:
                        print("Not run, because start failed:", *(t.__name__ for t in after_start), flush=True)
    sys.exit(not good)


if __name__ == "__main__":
    main()
