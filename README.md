# fedora-minimal

A [bootc](https://bootc-dev.github.io/bootc/) image and installer for one machine: a headless,
single-node [k0s](https://k0sproject.io) Kubernetes server, built from Fedora bootc's *minimal*
manifest. The operating system is a container image, and the server upgrades by pulling a new one.

GitHub builds the image every day and publishes it as `ghcr.io/trexx/fedora-minimal-bootc:chunked`.

The documentation is in [`docs/`](docs/README.md), and published as this repository's
[wiki](https://github.com/trexx/fedora-minimal-k8s-bootc/wiki).

- **[How-to guides](docs/how-to/README.md)**: install, upgrade and recover the server, and change
  the image. Installing erases the server's disk, so read that guide to the end before you start.
- **[Reference](docs/reference/README.md)**: what is in the image, and how it is built.
- **[Explanation](docs/explanation/README.md)**: why it is built this way, the risks it accepts, and
  how the disk unlocks by itself.

The reason for a single setting is usually in a comment next to it.
