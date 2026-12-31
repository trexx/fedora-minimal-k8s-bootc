# How to build the image yourself

GitHub builds every pull request and publishes everything merged to `main`. Build it yourself to try
a change first, or to publish while GitHub is unavailable.

## Before you begin

You need podman and `sudo`. The build runs as root.

## Try a change

```
./build.sh build
```

The build ends with bootc's own checks, and stops if software versions do not belong together. The
image is now in root's container storage as `ghcr.io/trexx/fedora-minimal-bootc:latest`.

This shows that the image can be built, not that it starts. For a change to the disk layout, the
initramfs or a service, [make an installer](install.md#make-the-installer) and try it in a virtual
machine.

## Publish by hand

The server upgrades to whatever you publish here.

```
sudo podman login ghcr.io
./build.sh rechunk
./build.sh push
```

`rechunk` arranges the image in layers, so that an upgrade only downloads what changed.

## Let GitHub publish

This is needed once per repository. In the settings of the `fedora-minimal-bootc` package on GitHub,
under **Manage Actions access**, add this repository with the **Write** role. Until then the last
step of the workflow fails with error 403.

## Related

- [All `build.sh` commands and build checks](../reference/build.md)
