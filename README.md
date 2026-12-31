# fedora-minimal

A [bootc](https://bootc-dev.github.io/bootc/) image and Anaconda installer ISO for one machine: a
headless, single-node [k0s](https://k0sproject.io) Kubernetes host built from the Fedora bootc
*minimal* manifest. The OS is an OCI image; the host upgrades by pulling a new one.

Most of the reasoning lives as comments next to the thing it explains. This file is the index.

## What is on the image

- Fedora bootc minimal plus CRI-O (upstream, from the stream matching the Kubernetes k0s bundles) with
  crun, k0s and etcdctl pinned by checksum, dropbear for SSH, systemd-networkd/resolved/timesyncd,
  thermald, nvme-cli, lvm2 and cryptsetup. [`customize.sh`](customize.sh) lists what is installed
  and, more importantly, what is deliberately not.
- k0s runs as a single controller+worker with kube-proxy, CoreDNS, metrics-server, the network
  provider and Helm disabled. Cilium (as CNI and kube-proxy replacement) and CoreDNS are installed on
  top after first boot, not by k0s. See [`files/etc/k0s/k0s.yaml`](files/etc/k0s/k0s.yaml) and
  [`k0scontroller.service`](files/usr/lib/systemd/system/k0scontroller.service).
- Host services in `files/usr/lib/systemd/system/`: weekly etcd defrag, daily NVMe health check,
  boot-time power tuning (replaces TLP), SELinux booleans for device access, a one-time `/data`
  relabel, and unlocking the disk with the TPM.
- Hardware assumptions: a single NVMe disk, Intel CPU and iGPU, a Nuvoton sensor chip, a Sonoff Zigbee
  dongle (exposed as `/dev/zigbee`) and a NanoKVM for the console. The hardware-specific bits are in
  `files/etc/modules-load.d/`, `files/usr/lib/udev/rules.d/` and `files/usr/libexec/power-tuning`.

## Build and publish

Prerequisites: rootful podman (every step runs under `sudo`), `/dev/fuse`, and a
`sudo podman login ghcr.io` for the push.

```
./build.sh build     # Containerfile -> ghcr.io/trexx/fedora-minimal-bootc:latest (bootc lint runs last)
./build.sh rechunk   # re-layers it for efficient upgrades -> :chunked
./build.sh push      # publishes :chunked, the tag the installed host upgrades from
./build.sh iso       # Anaconda ISO from :chunked -> output/bootiso/install.iso
./build.sh all       # all of the above, in order
```

`output/` is build output and is not tracked.

### CI

`.github/workflows/build.yml` runs `build.sh` on GitHub's hosted runner. Pull requests build, lint
and rechunk without pushing; merges to `main` and a daily schedule (12:40 UTC) publish
`:chunked`, so `bootc upgrade` on the host keeps receiving Fedora updates without a manual build.
Publishing needs a one-time grant: in the `fedora-minimal-bootc` package's settings, under "Manage
Actions access", add this repository with the Write role. `./build.sh iso` stays manual, since it
needs the real SSH key and produces a 2 GB file.

## Install

[`config.toml`](config.toml) carries the kickstart: UK keyboard, `en_GB`, Copenhagen time, hostname
`snake`, root locked with key-only SSH, and this layout on `nvme0n1`:

```
/boot/efi   600M   plain
/boot       1G     plain
LUKS2 container, one passphrase -> VG "fedora"
  /         20G    the OS image and /etc
  /var      200G   container storage, /var/lib/k0s (etcd), journal
  /data     rest   host-provisioned PVC storage
```

Replace the placeholder SSH key in `config.toml` before building an ISO. The ISO installs the image
embedded in it and then points the host at `ghcr.io/trexx/fedora-minimal-bootc:chunked` for upgrades
(bootc-image-builder does both, which is why the kickstart has no `ostreecontainer` line of its own).

Test a new ISO in a UEFI VM with a virtual NVMe disk before reinstalling the real machine.

## First boot

1. The initramfs asks for the LUKS passphrase on the console, with the UK keyboard layout.
   `tpm-unlock.service` then enrols the TPM, and later boots unlock by themselves. Remove the
   installer's USB stick first: it can change what GRUB measures.
2. SSH in as root with the key from the kickstart (dropbear, port 22).
3. Install Cilium (kube-proxy replacement mode; there is no kube-proxy) and CoreDNS. The admin
   kubeconfig is `/var/lib/k0s/pki/admin.conf`.
4. `/data` is relabelled `container_file_t` once by `data-relabel.service`; the SELinux booleans for
   `/dev/dri` and the Zigbee dongle are set on every boot by `selinux-booleans.service`.

## Upgrading

- OS: `bootc upgrade` (or `bootc upgrade --check` first), then reboot. `bootc rollback` returns to the
  previous deployment. `/etc` and `/var` persist; everything else comes from the image.
- Image: `./build.sh all` after changing anything here. The Fedora release is
  the `FROM` line in the `Containerfile`, which `build.sh` reads. It follows Fedora's tag, because
  Fedora deletes each day's image when it publishes the next. The daily build picks up the current
  one and prints its digest. Renovate offers a new Fedora version only once
  that version is released: it first raises the `allowedVersions` cap in `.github/renovate.json`, then
  opens a PR for the image, which is merged by hand.
- Disk unlock: `tpm-unlock.service` calculates at shutdown what the next boot will measure and enrols
  that too, so upgrades, rollbacks and kernel argument changes do not ask for the passphrase. A BIOS
  update, a Secure Boot change or a new GRUB configuration can. Enter it once, and the TPM is enrolled
  again. `journalctl -u tpm-unlock` shows what happened.
  If it asks and you do not know why, find out first: someone may have changed the boot files.
- The initramfs halts instead of opening a rescue shell, which could ask the TPM for the key. To
  recover, edit the boot entry in GRUB and add `rd.shell=1 SYSTEMD_SULOGIN_FORCE=1` for a shell, or
  `skip_tpm_lock` to skip the disk checks. Both then need the passphrase.
- k0s: Renovate opens a PR that updates `K0S_VERSION`/`K0S_SHA256` in `customize.sh`; it is never merged
  automatically. If k0s moved to a new etcd, the build fails until `ETCD_VERSION`/`ETCD_SHA256` match
  what `k0s version --all` reports (checksums from etcd's `SHA256SUMS`).
- CRI-O follows k0s by itself: `customize.sh` takes its stream from `K0S_VERSION`. A new Kubernetes
  minor fails the build until CRI-O has published the same one.

## Accepted risks

Deliberate trade-offs, each documented where it is made:

- `mitigations=off` on the kernel command line (`files/usr/lib/bootc/kargs.d/10-server.toml`).
- No host firewall: the minimal manifest ships none, and every workload on the node is our own.
  Network policy is Cilium's job.
- `container_use_devices` is on, giving containers broad device access; needed for the Zigbee serial
  device (`selinux-booleans.service`).
- The TPM unlocks the disk without the passphrase if the bootloader, Secure Boot settings, boot options,
  kernel and initramfs are the expected ones (PCRs 4, 7, 8 and 9). The initramfs then locks the TPM
  until the next boot (PCR 11), and the server halts if `/`, `/var` or `/data` is not on the encrypted
  disk. This does not protect against attacks on the running server, its memory or its firmware.
