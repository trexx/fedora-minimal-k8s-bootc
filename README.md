# fedora-minimal

A [bootc](https://bootc-dev.github.io/bootc/) image and installer for one machine: a headless,
single-node [k0s](https://k0sproject.io) Kubernetes server, built from Fedora bootc's *minimal*
manifest. The operating system is a container image, and the server upgrades by pulling a new one.

GitHub builds the image every day and publishes it as `ghcr.io/trexx/fedora-minimal-bootc:chunked`.

## Working on the server

These guides each take you through one job. Installing erases the server's disk, so read that one to
the end before you start.

- [How to install the server](docs/how-to/install.md)
- [How to upgrade the server, or go back](docs/how-to/upgrade.md)
- [How to recover a server that does not start by itself](docs/how-to/recover.md)

## Working on the image

Most changes only need a pull request, because GitHub builds and publishes what is merged.

- [How to build the image yourself](docs/how-to/build.md)
- [How to move to a new Fedora or k0s version](docs/how-to/update-versions.md)

## Looking something up

- [The image](docs/reference/image.md): software, services, disk layout, kernel arguments and the
  hardware it expects.
- [The build](docs/reference/build.md): `build.sh`, the GitHub workflow, Renovate, and the checks
  that can stop a build.

## Understanding the choices

- [About the design](docs/explanation/design.md): why it is built this way, and the risks it
  accepts.
- [About disk encryption and the TPM](docs/explanation/disk-encryption.md): how the disk unlocks by
  itself, and what that does and does not protect.

The reason for a single setting is usually in a comment next to it.
