# About the design

This image serves one server that runs containers and little else. Three wishes shaped it: CRI-O as
the container runtime, as few packages as possible, and current packages and kernels.

## Why an image

A traditional install drifts. Packages come and go, files in `/etc` get edited, and after a few
years nobody can say what is on the machine or rebuild it. Here the system is a container image
described in this repository. An upgrade replaces it as a whole and the previous one stays on the
disk, so a bad upgrade costs a restart rather than an evening.

The price is that small changes are slower. Installing one package means a pull request, a build and
a restart. For a server that changes rarely, that is a good trade.

## Why Fedora's minimal manifest

Fedora CoreOS is the obvious alternative, since it is also built for containers. It carries software
this server would never use, such as Docker Engine, and removing things from someone else's image is
harder than adding to a small one. CentOS would be calmer, but its packages and kernels are older.

Starting from the minimal manifest means that everything present is there for a reason. The same
thinking explains some unusual replacements. TLP and smartmontools would each bring in Python or
Perl, so two short scripts do their work instead.

## Why the versions move the way they do

Fedora deletes each day's base image when it publishes the next, so pinning one would break the
build within a day. The build follows the Fedora 45 tag and takes whatever is current. That gives up
exact reproducibility for steady security updates.

k0s gets the opposite treatment. It is pinned by checksum and only moves when someone merges the
change, because an unplanned Kubernetes upgrade is the kind that takes a cluster down. CRI-O and
etcdctl have to match it, and the build stops when they do not.

The server never upgrades itself either. A new image has been built and checked, but not started,
before it is published. Until that is automated, it is better that somebody is watching.

## Risks accepted on purpose

**CPU mitigations are off.** They cost performance, and mainly protect against untrusted code on the
same machine. Every workload here is our own. That reasoning would fail the day someone else's code
ran on it.

**There is no host firewall.** The server is on a home network, and Cilium decides what may reach a
pod. Services on the host itself, such as SSH and the Kubernetes API, are open to that whole
network.

**Containers get wide access to devices.** The Zigbee dongle needs it, and SELinux has no narrower
setting for serial devices. A policy module could be written, but it would have to be loaded at
every boot.

**The TPM opens the disk without a person present.** That one has its own page: [About disk
encryption and the TPM](disk-encryption.md).
