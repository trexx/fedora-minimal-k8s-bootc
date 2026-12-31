# How to move to a new Fedora or k0s version

Renovate opens a pull request for each new version. Fedora's own package updates need nothing from
you: they arrive with the daily build.

## k0s

1. Read the k0s release notes. Kubernetes supports moving up one minor version at a time.
2. If the build of Renovate's pull request passes, merge it.
3. If it fails because `ETCD_VERSION` does not match, set `ETCD_VERSION` in
   [`customize.sh`](../../customize.sh) to the version named in the error, and `ETCD_SHA256` to the
   checksum of `etcd-<version>-linux-amd64.tar.gz` from `SHA256SUMS` on the etcd release page.
4. If it fails on CRI-O, that project has not published the new Kubernetes minor version yet. Wait,
   and run the build again later.

CRI-O needs no change of its own, because its version follows k0s.

## Fedora

1. After a Fedora release, Renovate raises the limit in
   [`renovate.json`](../../.github/renovate.json) and then opens a pull request for the `FROM` line
   in the [`Containerfile`](../../Containerfile).
2. Try the image in a virtual machine before you merge. A new release changes the kernel, systemd
   and the installer all at once.
3. Merge it, then [upgrade the server](upgrade.md).

## If the build stops on the kernel version

The build refuses kernel 7.4 and newer, because Cilium cannot load its programs there. When the
Cilium version you run includes the fix for
[cilium/ebpf#2152](https://github.com/cilium/ebpf/issues/2152), remove the check near the top of
`customize.sh`.
