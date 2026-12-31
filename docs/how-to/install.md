# How to install the server

This guide takes you from an empty machine, or one you want to replace, to a running k0s node. The
installer **erases all of `nvme0n1`**, including `/data`.

## Before you begin

- Back up everything you need from the server.
- Turn on the TPM and Secure Boot in the BIOS. Without them the server still works, but asks for the
  disk passphrase at every start.
- Reserve the server's address on the router. The API server's certificate names `192.168.0.10`; if
  yours differs, change `sans` in [`k0s.yaml`](../../files/etc/k0s/k0s.yaml) and publish the image
  first.
- Choose a disk passphrase and store it somewhere other than the server.

## Make the installer

1. In [`config.toml`](../../config.toml), replace the placeholder on the `sshkey` line with your
   public key. Root has no password, so without this you cannot log in. Leave the change out of Git.
2. Fetch the published image and build the installer from it:

   ```
   sudo podman pull ghcr.io/trexx/fedora-minimal-bootc:chunked
   ./build.sh iso
   ```

   The result is `output/bootiso/install.iso`, about 2 GB. To install an image you built yourself,
   run `./build.sh build` and `./build.sh rechunk` instead of the first command.
3. If the layout, the kickstart or the initramfs changed since the last install, try the installer
   in a UEFI virtual machine first. It needs a virtual NVMe disk of at least 256 GB.

## Install

1. Write the ISO to a USB stick and start the server from it.
2. Enter the disk passphrase when the installer asks. It then installs without further questions and
   restarts.
3. Remove the USB stick as soon as the server restarts. It can change what the TPM measures.
4. Enter the passphrase at the prompt on the console. This enrols the TPM.
5. Log in with `ssh root@192.168.0.10`. SSH warns that the host key has changed if you have replaced
   an older install. That is expected this once.

## Check that it unlocks by itself

Restart with `systemctl reboot`. The server should come back without asking for the passphrase. If
it does ask, see what went wrong:

```
journalctl -u tpm-unlock
```

## Start the cluster

Install Cilium in kube-proxy replacement mode, then CoreDNS. k0s installs neither, and the node
stays `NotReady` until Cilium runs. The admin kubeconfig is `/var/lib/k0s/pki/admin.conf`.

## Related

- [Disk layout and services](../reference/image.md)
- [About disk encryption and the TPM](../explanation/disk-encryption.md)
