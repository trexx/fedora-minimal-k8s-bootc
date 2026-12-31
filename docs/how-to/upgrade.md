# How to upgrade the server, or go back

The server does not upgrade by itself. A new image is published every day, and you choose when to
take it.

## Upgrade

1. See whether there is a new image:

   ```
   bootc upgrade --check
   ```

2. Download it. The running system does not change yet:

   ```
   bootc upgrade
   ```

3. Restart when it suits you, with `systemctl reboot`. Everything on the server stops until it is
   back.
4. Check the result:

   ```
   bootc status
   k0s kubectl get nodes
   ```

The disk unlocks by itself after an upgrade. If the server asks for the passphrase, see [How to
recover a server that does not start by itself](recover.md).

## Go back

If the new image misbehaves, return to the previous one:

```
bootc rollback
systemctl reboot
```

Two things to know before you do:

- `/var` and `/data` are shared by both images, so your data stays as it is now. If the upgrade also
  moved k0s to a new Kubernetes minor version, the older k0s may not work with data the newer one
  wrote.
- Changes you made to `/etc` since the upgrade are not carried back.

The next `bootc upgrade` offers the newest image again. If that image has the same problem, wait
until it is fixed.
