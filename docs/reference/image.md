# Image reference

What `ghcr.io/trexx/fedora-minimal-bootc` contains and expects. Paths under `files/` are copied to
the same path in the image.

## Software

| Component | Version | Set in |
|---|---|---|
| Fedora bootc, minimal manifest | the `FROM` tag, rebuilt daily | `Containerfile` |
| Kernel | Fedora's newest, below 7.4 | `customize.sh` |
| k0s | `K0S_VERSION`, checked by checksum | `customize.sh` |
| CRI-O | newest patch of the Kubernetes minor version in k0s | `files/etc/yum.repos.d/cri-o.repo` |
| etcdctl | `ETCD_VERSION`, equal to the etcd in k0s | `customize.sh` |

The other packages come from Fedora and are listed in the `dnf install` command in `customize.sh`.
crun is the container runtime, dropbear the SSH server, and systemd handles the network, DNS and
time.

## Disk layout

The kickstart in `config.toml` creates this on `nvme0n1`:

| Mount | Size | Encrypted | Contents |
|---|---|---|---|
| `/boot/efi` | 600 MB | no | shim and GRUB |
| `/boot` | 1 GB | no | kernels, initramfs, boot entries |
| `/` | 20 GB | yes | the OS image and `/etc` |
| `/var` | 200 GB | yes | containers, `/var/lib/k0s` with etcd, the journal, SSH host keys |
| `/data` | the rest | yes | storage for pods |

The encrypted volumes are logical volumes in the volume group `fedora`, inside one LUKS2 container.

## System settings

| Setting | Value |
|---|---|
| Hostname and Kubernetes node name | `snake` |
| Address | DHCP on every Ethernet port |
| Login | `root` over SSH on port 22, by key only |
| Keyboard, language, time zone | UK, `en_GB.UTF-8`, `Europe/Copenhagen` |
| Journal | kept for 7 days |
| Swap, suspend, systemd-oomd | none |

## Kubernetes

k0s runs as a single controller and worker. Its configuration is `files/etc/k0s/k0s.yaml`, and the
command line is in `k0scontroller.service`.

| Setting | Value |
|---|---|
| Disabled k0s components | control API, CoreDNS, endpoint reconciler, Helm, konnectivity, kube-proxy, metrics-server, network provider, node role |
| Datastore | etcd |
| Pod network | `10.244.0.0/24` |
| Extra name in the API certificate | `192.168.0.10` |
| Unused container images | removed after 168 hours |
| Admin kubeconfig | `/var/lib/k0s/pki/admin.conf` |

## Services

Units added by this image, in `files/usr/lib/systemd/system/`:

| Unit | Runs | Does |
|---|---|---|
| `k0scontroller.service` | at boot | runs k0s |
| `tpm-unlock.service` | at boot and shutdown | enrols the TPM for this boot and the next |
| `check-volumes.service` | at boot | halts the server if `/var` or `/data` is not on the encrypted disk |
| `selinux-booleans.service` | at boot | lets containers use `/dev/dri` and serial devices |
| `power-tuning.service` | at boot | sets CPU, GPU and device power options |
| `data-relabel.service` | first boot | labels `/data` as `container_file_t` |
| `nvme-health.timer` | daily | logs drive health, and fails on a problem |
| `etcd-defrag.timer` | Sundays at 03:00, up to 30 minutes later | defragments etcd |

`tpm-lock.service` runs in the initramfs. It locks the TPM and halts the server if `/` is not on the
encrypted disk. Its source is `files/usr/lib/dracut/modules.d/90tpm-lock/`.

## Kernel arguments

Set in `files/usr/lib/bootc/kargs.d/`, and applied on install and on every upgrade.

| Argument | Effect |
|---|---|
| `mitigations=off` | turns off the mitigations for CPU vulnerabilities |
| `workqueue.power_efficient=true` | lets idle CPU cores sleep longer |
| `rd.luks.options=tpm2-device=auto,discard` | tries the TPM before asking for the passphrase, and passes TRIM to the drive |
| `rd.shell=0`, `rd.emergency=halt` | halts when the initramfs fails, without a shell |
| `systemd.gpt_auto=0` | does not mount partitions by their type |
| `systemd.import_credentials=no` | ignores settings from the firmware's SMBIOS tables |
| `noresume` | never starts from a hibernation image |

The installer adds `root=`, `rd.luks.uuid=`, `rd.lvm.lv=` and `vconsole.keymap=`. Without
`rd.luks.uuid=`, `tpm-unlock`, `tpm-lock` and `check-volumes` do nothing. `skip_tpm_lock` is never
set; it turns off `tpm-lock` and `check-volumes`.

## TPM measurements

The TPM releases the disk key only when these registers (PCRs) match:

| PCR | Covers |
|---|---|
| 4 | shim, GRUB and the kernel |
| 7 | the Secure Boot settings |
| 8 | GRUB's commands and the kernel command line |
| 9 | the files GRUB reads, including its configuration and the initramfs |
| 11 | must be zero; `tpm-lock.service` changes it once the disk is unlocked |

LUKS holds the passphrase, a key file in `/var/lib/tpm-unlock/` for changing the enrolment, and one
or two TPM keys.

## Hardware

| Hardware | Configured in |
|---|---|
| One NVMe drive, `nvme0n1` | `config.toml` |
| Intel CPU and GPU | `files/usr/libexec/power-tuning` |
| Nuvoton sensor chip (`nct6775`) | `files/etc/modules-load.d/sensors.conf` |
| Sonoff Zigbee dongle, as `/dev/zigbee` | `files/usr/lib/udev/rules.d/99-zigbee.rules` |
| TPM 2.0 and Secure Boot, optional | BIOS |
