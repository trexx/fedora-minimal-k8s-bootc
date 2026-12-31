# How to recover a server that does not start by itself

Use this guide when the server asks for the disk passphrase or halts while it starts. You need its
console, and for most of the repairs the passphrase.

## If it asks for the passphrase

After an ordinary restart or upgrade there should be no prompt. Think about what changed before you
type anything, because a changed boot file or a swapped disk looks the same.

- **You changed the BIOS, the Secure Boot settings or GRUB's configuration, or this is the first
  start.** Enter the passphrase. The TPM learns the new values, and the next start needs nothing.
- **You edited the boot options or chose the older entry in GRUB.** Enter the passphrase. The next
  normal start needs nothing.
- **You do not know why.** Do not enter it yet. Look at the machine: has it been opened, is that
  your drive, is anything plugged in? If you cannot explain the prompt, [reinstall](install.md) from
  a USB stick you trust.

If the prompt returns at every start, read the log from the last shutdown and from this start:

```
journalctl -b -1 -u tpm-unlock
journalctl -b -u tpm-unlock
```

## If it halts

The last lines on the screen say why. Read them from the console, because a halted server cannot be
reached over the network.

- **`/sysroot`, `/var` or `/data` "is not on the encrypted disk".** The server found another volume
  with the same name or ID. Turn it off, remove every other drive and USB stick, and start it again.
  If you did not add a drive, treat it as tampering.
- **"Boot has failed".** The initramfs could not reach the disk. If this began with an upgrade,
  start the previous image: choose the second entry in the GRUB menu and enter the passphrase. Once
  it is up, run `bootc rollback` to keep it.

## Get a rescue shell

If the previous image does not start either:

1. Highlight the entry in the GRUB menu and press `e`. GRUB uses the US keyboard layout.
2. At the end of the line that starts with `linux`, add:

   ```
   rd.shell=1 SYSTEMD_SULOGIN_FORCE=1
   ```

3. Press Ctrl+X and enter the passphrase. The prompt after GRUB uses the UK layout.
4. When the boot fails, press Enter to get the shell.

The change is for one start only, and the TPM does not accept it for later ones.

## Start without the disk checks

If a check halts a server that you know is in order, add `skip_tpm_lock` in the same way. It turns
off the check on the disks and leaves the TPM unlocked, so restart normally as soon as you have
fixed the cause.

## Related

- [About disk encryption and the TPM](../explanation/disk-encryption.md)
- [Which measurements the TPM checks](../reference/image.md#tpm-measurements)
