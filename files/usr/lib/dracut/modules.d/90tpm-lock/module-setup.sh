#!/usr/bin/bash
# Adds tpm-lock.service to the initramfs.
# shellcheck disable=SC2154  # dracut sets the variables

check() {
    return 255
}

depends() {
    echo crypt lvm systemd-pcrextend tpm2-tss
}

install() {
    inst_multiple cat /usr/libexec/on-encrypted-disk
    inst_script "$moddir/tpm-lock.sh" /usr/libexec/tpm-lock
    inst_simple "$moddir/tpm-lock.service" "$systemdsystemunitdir/tpm-lock.service"
    $SYSTEMCTL -q --root "$initdir" add-requires initrd-root-fs.target tpm-lock.service
}
