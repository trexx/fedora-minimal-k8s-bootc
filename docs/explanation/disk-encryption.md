# About disk encryption and the TPM

A server in a cupboard has to come back by itself after a power cut. An encrypted disk normally
needs somebody to type a passphrase. The TPM, a small security chip in the computer, resolves that:
it keeps the disk key and hands it over at boot, but only if the boot looks right.

Everything interesting is in what "looks right" means, and in what happens just after the key is
handed over.

## What the TPM recognises

As the computer starts, each stage records a checksum of the next one in the TPM: the boot loader,
its commands, the kernel, the initramfs. Nothing can take a record back until the next restart. The
disk key is tied to the expected records, so a changed kernel or an added boot option leaves the
disk locked, and the server falls back to asking for the passphrase.

Binding the key to the Secure Boot settings alone is more common and much simpler, since those
rarely change. It is also much weaker. In a test, adding `init=/usr/bin/bash` to the boot options
was enough to get a root shell with the disk unlocked, because Secure Boot does not look at boot
options.

## Why upgrades do not ask for the passphrase

A strict check has an obvious problem: every upgrade changes the kernel or the boot options, so
every upgrade would look like an attack. The records are only checksums of known files, though, so
they can be worked out in advance. At shutdown, after the new boot entry has been written, the
server replays the log of its own boot with the new files filled in, and adds the result as a second
accepted boot.

If the calculation is wrong, nothing is lost. The server asks for the passphrase once and learns the
new values.

A UKI, a single signed file with the kernel, initramfs and options inside, would make this simpler.
The image does not use one, because Fedora's bootc installs start through GRUB and separate files.

## Why `/` is encrypted when it holds nothing secret

`/` is a public container image plus a few settings. Reading it is harmless. Changing it is not.

The TPM's records stop at the initramfs. If `/` were unencrypted, somebody could connect the drive
to another computer, add a service to `/etc` and put it back. The boot would look right, the TPM
would hand over the key, and their program would run as root with everything unlocked. With a
passphrase there is at least a person who has to be there. With a TPM there is not.

## Why the TPM is locked again

Encrypting `/` leaves one trick. An attacker can add a second disk with their own system on it, with
the same names as the real one. The boot files are untouched, so the TPM hands over the key, and
then the server might start from the wrong disk. That also happened in a test.

Two things prevent it. The initramfs checks that `/` is on the disk it just unlocked, and halts the
server if it is not. Before that, it changes one more record in the TPM, so that nothing that starts
later can ask for the key again. This is also why a failed boot halts instead of opening a rescue
shell: a shell at the wrong moment could simply ask.

## What this does not protect

**A running server.** Once it is up, the disk is unlocked. Attacks over the network, and on its
memory, are as possible as on any other server.

**You, from a fake prompt.** Somebody could replace the boot files, or the whole disk, with
something that only shows a passphrase prompt and records what you type. The TPM cannot warn you.
The warning is the prompt itself: after an ordinary restart there should not be one.

**Against an old copy.** Somebody who copied the encrypted disk can put that copy back later. It is
still unreadable to them, but the server would start in its older state, with any security holes it
had then.

**Against the firmware.** Everything above trusts the BIOS and the TPM. A remote console such as a
NanoKVM counts as a keyboard and possibly a USB stick, so its password matters as much as the lock
on the door.

## Is it worth it?

Typing the passphrase at every start would be simpler and slightly safer. It would also leave the
house without its server after every power cut until somebody is at the console. The TPM trades a
little protection against a skilled intruder for a server that recovers by itself, and most of the
machinery here exists to keep that trade small.
