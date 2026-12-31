#!/usr/bin/env bash
# Customizations applied to the fedora-minimal bootc image.
# Invoked from the Containerfile via a bind mount, so this script is never part of the
# built image and does not need cleaning up afterwards. The config it installs lives
# in the files/ tree, bind-mounted alongside it at /tmp/files.

# Set pipefail to display failures within the script and avoid false-positive successful builds.
set -xeuo pipefail

# Pinned third-party binaries. When bumping, take the digests from the upstream checksum
# files rather than computing them locally: sha256sums.txt on the k0s release page and
# SHA256SUMS on the etcd one (k0s also ships a cosign .sig, which is not needed here).
# etcdctl is pinned to the etcd version k0s actually embeds -- check "k0s version --all"
# before bumping either, since a client newer than the server is a latent problem.
#
# Renovate updates the two K0S_ lines (.github/renovate.json matches them as written, so keep
# them together). It does not touch etcdctl; the check below the downloads fails the build when
# the two no longer match.
K0S_VERSION="v1.37.4+k0s.0"
K0S_SHA256="db366ea4f8b0a36e1e55f64d76e5a42f2f33ac4c4e419e9811060ea420121cb4"
ETCD_VERSION="v3.7.4"
ETCD_SHA256="a0d47d07d081c12611fe69dc81a16ae8dd758401c0fe3a83d508823a1dac558e"

# Cilium cannot load its eBPF programs on kernel 7.4 or newer, which leaves pods without a
# network, until it ships the fix for https://github.com/cilium/ebpf/issues/2152. Every build
# installs Fedora's newest kernel, whatever the base image contains, so stop here rather
# than find out on the host. Remove this once the Cilium in use has the fix.
kernel="$(rpm -q --qf '%{VERSION}' kernel-core)"
if printf '%s\n' 7.4 "$kernel" | sort -VC; then
  echo "kernel ${kernel} is 7.4 or newer, which Cilium does not support yet (cilium/ebpf#2152)" >&2
  exit 1
fi

# The CRI-O repo has to land before the dnf transaction, so it is copied ahead of the rest
# of the files/ tree (which must go down after dnf, to win over package-shipped config).
# The later "cp -a" re-copies it harmlessly.
install -D -m0644 /tmp/files/etc/yum.repos.d/cri-o.repo /etc/yum.repos.d/cri-o.repo

# CRI-O follows k0s: both have to be on the same Kubernetes minor, so the repo file takes its
# stream (v1.37 for k0s v1.37.4+k0s.0) from this dnf variable instead of naming one itself.
k8s_stream="${K0S_VERSION%%+*}"
k8s_stream="${k8s_stream%.*}"
mkdir -p /etc/dnf/vars
echo "$k8s_stream" > /etc/dnf/vars/k8s_stream

# Install required packages for our custom bootc image.
# Note that using a minimal manifest means we need to add critical components specific to our
# use case and environment. For example, install networking and SSH - not every use case will
# want SSH, so it's not included in minimal.
#
# Deliberately absent: systemd-timesyncd (no such package on F44 -- the binary ships in
# systemd-udev), and containernetworking-plugins (Cilium supplies its own CNI binary).
# util-linux is named explicitly because fstrim.timer lives there, not in util-linux-core.
# tzdata and glibc-langpack-en are what the kickstart's timezone and lang lines need: without
# them Anaconda silently leaves the host on UTC and C.UTF-8.
#
# nvme-cli rather than smartmontools: this box is NVMe-only, and smartmontools pulls
# smartmontools-selinux via a rich dependency, which drags in policycoreutils-python-utils
# and ~55 MB of Python. nvme-health.timer replaces smartd -- see files/usr/libexec.
#
# No tlp either: it is Perl and requires usbutils, which requires python3, so between them
# perl-libs, python3-libs, hwdata and groff-base added ~80 MB. power-tuning.service writes
# the same sysfs values with no dependencies at all -- see files/usr/libexec/power-tuning.
#
# intel-gpu-firmware is for pods that use the iGPU through /dev/dri. The kernel ships the i915
# driver but not the GuC, HuC and DMC firmware it loads.
#
# lvm2 and cryptsetup are for the encrypted disk, which holds /, /var and /data (see the kickstart
# in config.toml).
#
# tpm2-tools reads the boot measurements for tpm-unlock.service.
dnf --setopt=install_weak_deps=False -y install \
  curl \
  vim-minimal \
  cri-o \
  crun \
  systemd-networkd \
  systemd-resolved \
  dropbear \
  thermald \
  nvme-cli \
  intel-gpu-firmware \
  authselect \
  policycoreutils \
  lvm2 \
  cryptsetup \
  tpm2-tools \
  tar \
  tzdata \
  glibc-langpack-en \
  util-linux

# Fedora has a much older cri-o of its own, which dnf falls back to if the upstream repo cannot
# be reached.
crio_version="$(rpm -q --qf '%{VERSION}' cri-o)"
if [ "v${crio_version%.*}" != "$k8s_stream" ]; then
  echo "cri-o ${crio_version} does not match k0s ${K0S_VERSION}" >&2
  exit 1
fi

# Fetch k0s and etcdctl into /usr/bin. The upstream installer drops them in /usr/local/bin,
# which on bootc is a symlink to /var/usrlocal -- writable and persistent, but outside image
# management and invisible to rollback.
curl -fsSL -o /usr/bin/k0s \
  "https://github.com/k0sproject/k0s/releases/download/${K0S_VERSION//+/%2B}/k0s-${K0S_VERSION//+/%2B}-amd64"
echo "${K0S_SHA256}  /usr/bin/k0s" | sha256sum -c -
chmod 0755 /usr/bin/k0s

curl -fsSL -o /tmp/etcd.tar.gz \
  "https://github.com/etcd-io/etcd/releases/download/${ETCD_VERSION}/etcd-${ETCD_VERSION}-linux-amd64.tar.gz"
echo "${ETCD_SHA256}  /tmp/etcd.tar.gz" | sha256sum -c -
tar -xzf /tmp/etcd.tar.gz -C /usr/bin --strip-components=1 --no-same-owner \
  "etcd-${ETCD_VERSION}-linux-amd64/etcdctl"
rm -f /tmp/etcd.tar.gz

# etcdctl has to match the etcd k0s embeds.
embedded_etcd="v$(k0s version --all | sed -n 's/^etcd *: *//p')"
if [ "$embedded_etcd" != "$ETCD_VERSION" ]; then
  echo "k0s ${K0S_VERSION} embeds etcd ${embedded_etcd}, but ETCD_VERSION is ${ETCD_VERSION}" >&2
  exit 1
fi

# Lay down the config tree. This runs after the dnf install so our files win over
# anything a package ships at the same path. --no-preserve=ownership matters: the bind mount
# carries the host checkout's uid/gid (the build is rootful, so nothing remaps it), and a
# plain "cp -a" would bake that into the image. Modes and timestamps are still preserved.
cp -a --no-preserve=ownership /tmp/files/. /

# Rebuild the initramfs so that it can start from the encrypted disk; the one in the base image has
# no LVM. The settings are in files/usr/lib/dracut/. dracut can leave a module out and still exit
# 0, so check that they are all in there.
kernel_dir="$(echo /usr/lib/modules/*)"
mkdir /var/roothome                         # /root links to it, and dracut copies /root
dracut --force "$kernel_dir/initramfs.img" "${kernel_dir##*/}"
rmdir /var/roothome
modules="$(lsinitrd --mod "$kernel_dir/initramfs.img")"
for module in ostree bootc crypt systemd-cryptsetup lvm tpm2-tss systemd-pcrextend tpm-lock; do
  grep -qx "$module" <<< "$modules" || { echo "the initramfs has no $module module" >&2; exit 1; }
done

# The deployed root is read-only and immutable, so anything mounted or written under / at a
# non-standard path needs a home in the image. /data is the mount point for the LV of the same
# name; without it Anaconda crashes after it has already partitioned the disk. /opt/cni is
# where CRI-O (at startup) and Cilium (its CNI plugin) write; files/usr/lib/tmpfiles.d/cni.conf
# creates the writable directory behind the link.
mkdir /data
ln -s /var/opt/cni /opt/cni

authselect select local --force

# The /data SELinux label rule ships as files/etc/selinux/.../file_contexts.local rather
# than being generated here with semanage -- see the comment in that file. Applying it to
# the real filesystem is data-relabel.service's job at runtime.

# Headless server: nothing should ever suspend it.
systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target

# No systemd-oomd: it kills whole units under memory pressure, and k0s and CRI-O are units like
# any other. The kubelet evicts pods instead. Masked because Fedora's presets enable both.
systemctl mask systemd-oomd.service systemd-oomd.socket

systemctl enable \
  crio.service \
  k0scontroller.service \
  etcd-defrag.timer \
  data-relabel.service \
  selinux-booleans.service \
  tpm-unlock.service \
  check-volumes.service \
  systemd-networkd.service \
  systemd-resolved.service \
  systemd-timesyncd.service \
  power-tuning.service \
  thermald.service \
  nvme-health.timer \
  fstrim.timer \
  dropbear.service

# Remove leftover build artifacts from installing packages from the final built image.
dnf clean all
rm /var/{log,cache,lib}/* -rf

# /run and /tmp are runtime-only and must be empty in the image; package scriptlets leave
# state behind in /run during the build (dnf, lvm, selinux-policy), which the bootc linter
# flags. /tmp is left alone: the only things in it are this script and the files/ tree,
# both bind mounts that are not committed to the image and cannot be removed while mounted.
#
# The "|| true" is required, not defensive: podman bind-mounts /run/secrets and
# /run/systemd/resolve/stub-resolv.conf, so rm hits EBUSY on them. Those are mounts rather
# than image content and never get committed, so removing everything else is the goal.
rm -rf /run/* 2>/dev/null || true

# Run the bootc linter to avoid encountering certain bugs and maintain content quality.
# Place this as the final command. Warnings are fatal: a lint that fires here fails the build
# instead of surfacing on the host later.
bootc container lint --fatal-warnings
