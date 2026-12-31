# fedora-minimal documentation

fedora-minimal is a bootc image and installer for one machine: a headless, single-node k0s
Kubernetes server. The operating system is a container image. GitHub builds a new one every day, and
the server upgrades by pulling it.

## [How-to guides](how-to/README.md)

Steps for one job at a time: installing the server, upgrading it, getting it back when it does not
start, and changing the image.

## [Reference](reference/README.md)

The facts to look up while you work: the software, services, disk layout and kernel arguments in the
image, the build commands, and the checks that can stop a build.

## [Explanation](explanation/README.md)

Background to read away from the keyboard: why the server runs from an image, which risks it accepts,
and what the TPM does and does not protect.
