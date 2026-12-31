#!/usr/bin/bash
# Run by tpm-lock.service in the initramfs.
set -euo pipefail

if [ -e /sys/class/tpm/tpm0 ]; then
  # Without SYSTEMD_FORCE_MEASURE this does nothing on a system that starts with GRUB, and still
  # succeeds. Hence also the check that PCR 11 is no longer zero.
  SYSTEMD_FORCE_MEASURE=1 /usr/lib/systemd/systemd-pcrextend --pcr=11 tpm-lock
  if ! [[ $(< /sys/class/tpm/tpm0/pcr-sha256/11) =~ [1-9A-Fa-f] ]]; then
    echo "PCR 11 did not change, so the TPM is not locked" >&2
    exit 1
  fi
fi

/usr/libexec/on-encrypted-disk /sysroot
