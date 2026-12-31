#!/usr/bin/env bash
# Makes the disks for vm.py. build.sh runs this as root, in a container of the image to install.
#
#   make-disk.sh encrypted  FILE KEY PASSPHRASE   the layout in config.toml
#   make-disk.sh plain-root FILE KEY PASSPHRASE   the layout before / was encrypted
#   make-disk.sh fake       FILE KEY PASSPHRASE   not a system: a / with the same name as the real one
#
# This is not the real installer, which takes far longer to build. The volumes are smaller, and
# the boot messages and the passphrase prompt also go to the serial port.
set -euo pipefail

layout=$1 file=$2 key=$3 passphrase=$4
target=/target
# The host has the only udev, and it does not know about this container.
export DM_DISABLE_UDEV=1

loop=
luks=
pv=       # what the volume group is on
# The volume group gets its real name last, in case the host has a "fedora" of its own.
vg=test-$$

lvm() { command lvm "$1" --devices "$pv" "${@:2}"; }

# The host notices new devices too, and may still be looking at them.
patiently() {
  for _ in {1..20}; do
    "$@" && return
    sleep 0.5
  done
  return 1
}

cleanup() {
  umount "$target-var" 2> /dev/null || true
  umount -R "$target" 2> /dev/null || true
  [ -z "$pv" ] || patiently lvm vgchange -an || true
  [ -z "$luks" ] || [ ! -e "/dev/mapper/$luks" ] || patiently cryptsetup close "$luks" || true
  [ -z "$loop" ] || losetup -d "$loop"
}
trap cleanup EXIT

rm -f "$file"
if [ "$layout" = fake ]; then
  truncate -s 1G "$file"
  loop=$(losetup -f --show "$file")
  pv=$loop
  patiently lvm vgcreate "$vg" "$pv"
  lvm lvcreate -y -l 100%FREE -n root "$vg"
  mkfs.xfs -q "/dev/$vg/root"
  patiently lvm vgchange -an "$vg"
  patiently lvm vgrename "$vg" fedora
  exit
fi

truncate -s 40G "$file"
root_partition=
[ "$layout" = encrypted ] || root_partition='size=12G, type=L'
# bootc also installs GRUB for a BIOS, in the 1 MB partition.
sfdisk -q "$file" <<S
label: gpt
size=600M, type=U
size=1G, type=L
size=1M, type=21686148-6449-6E6F-744E-656564454649
$root_partition
type=CA7D7CCB-63ED-4C53-861C-1742536059CC
S
loop=$(losetup -fP --show "$file")
efi=${loop}p1 boot=${loop}p2 crypt=${loop}p4
[ "$layout" = encrypted ] || crypt=${loop}p5

printf %s "$passphrase" | cryptsetup luksFormat -q --type luks2 "$crypt" -
uuid=$(cryptsetup luksUUID "$crypt")
luks=luks-$uuid
printf %s "$passphrase" | cryptsetup open "$crypt" "$luks" -

pv=/dev/mapper/$luks
patiently lvm vgcreate "$vg" "$pv"
[ "$layout" != encrypted ] || lvm lvcreate -y -L 12G -n root "$vg"
lvm lvcreate -y -L 16G -n var "$vg"
lvm lvcreate -y -l 100%FREE -n data "$vg"

if [ "$layout" = encrypted ]; then
  root=/dev/$vg/root
  # The real installer uses the ID of the file system. With the name, a fake disk always gets
  # in first, because the real one has to be unlocked.
  options=(--root-mount-spec /dev/mapper/fedora-root --karg "rd.luks.uuid=$luks" --karg rd.lvm.lv=fedora/root)
else
  root=${loop}p4
fi
mkfs.vfat -F 32 "$efi" > /dev/null
for device in "$boot" "$root" "/dev/$vg/var" "/dev/$vg/data"; do mkfs.xfs -q "$device"; done
[ "$layout" = encrypted ] || options=(--root-mount-spec "UUID=$(blkid -s UUID -o value "$root")")

mkdir -p "$target"
mount "$root" "$target"
mkdir "$target/boot"
mount "$boot" "$target/boot"
mkdir "$target/boot/efi"
mount "$efi" "$target/boot/efi"
boot_uuid=$(blkid -s UUID -o value "$boot")
# --generic-image also keeps bootc from adding a boot entry to the firmware of this computer.
bootc install to-filesystem --generic-image --skip-fetch-check --skip-finalize \
  --root-ssh-authorized-keys "$key" --boot-mount-spec "UUID=$boot_uuid" "${options[@]}" \
  --karg console=tty0 --karg console=ttyS0 "$target"

# What the installer does after bootc: move /var to its own volume, and write the settings that
# belong to this server. Copying passwd first gives the new files its SELinux label.
stateroot=$target/ostree/deploy/default
etc=$(echo "$stateroot"/deploy/*.0/etc)
mkdir -p "$target-var"
mount "/dev/$vg/var" "$target-var"
cp -a "$stateroot/var/." "$target-var/"
chcon --reference="$stateroot/var" "$target-var"
umount "$target-var"
for f in fstab crypttab hostname; do cp -a "$etc/passwd" "$etc/$f"; done
cat > "$etc/fstab" <<F
UUID=$boot_uuid /boot xfs defaults 0 0
UUID=$(blkid -s UUID -o value "$efi") /boot/efi vfat umask=0077,shortname=winnt 0 2
/dev/mapper/fedora-var /var xfs defaults 0 0
/dev/mapper/fedora-data /data xfs defaults 0 0
F
echo "$luks UUID=$uuid none discard" > "$etc/crypttab"
echo snake > "$etc/hostname"

umount -R "$target"
patiently lvm vgchange -an "$vg"
patiently lvm vgrename "$vg" fedora
patiently cryptsetup close "$luks"
pv='' luks=''
