# Build reference

## `build.sh`

Every command runs podman through `sudo`.

| Command | Result |
|---|---|
| `./build.sh build` | builds `:latest` from the `Containerfile` and `customize.sh`, then runs bootc's checks |
| `./build.sh rechunk` | arranges `:latest` into layers for smaller upgrades, as `:chunked` |
| `./build.sh push` | publishes `:chunked`; needs `sudo podman login ghcr.io` |
| `./build.sh iso` | builds `output/bootiso/install.iso` from the local `:chunked` and `config.toml` |
| `./build.sh all` | runs the four above in order |

| Environment variable | Default |
|---|---|
| `IMAGE` | `ghcr.io/trexx/fedora-minimal-bootc` |
| `PODMAN_SECURITY_OPT` | `label=type:container_runtime_t` |

`output/` is not tracked by Git.

## Checks that stop a build

| Check | Fails when |
|---|---|
| Kernel | the kernel is 7.4 or newer |
| CRI-O | its minor version differs from the Kubernetes in k0s |
| etcd | `ETCD_VERSION` differs from the etcd in k0s |
| Checksums | a k0s or etcd download differs from its checksum |
| initramfs | a module needed to unlock the disk is missing |
| `bootc container lint` | the image breaks one of bootc's rules |
| File owner, on GitHub only | a file from `files/` is not owned by root |

No check starts the image.

## GitHub workflow

`.github/workflows/build.yml` runs on `ubuntu-24.04`:

| Trigger | Builds | Publishes `:chunked` |
|---|---|---|
| Pull request | yes | no |
| Merge to `main` | yes | yes |
| Daily, scheduled for 12:40 UTC | yes | yes |
| Started by hand | yes | yes |

GitHub often starts the daily run several hours late. It turns off scheduled runs in a public
repository after 60 days without activity.

## Wiki workflow

`.github/workflows/wiki.yml` runs when `docs/` changes:

| Trigger | Generates the pages | Publishes the wiki |
|---|---|---|
| Pull request | yes | no |
| Merge to `main` | yes | yes |
| Started by hand | yes | yes |

Each publish overwrites the whole wiki, so edits made there are lost.

## Renovate

`.github/renovate.json` extends the shared settings in `trexx/actions`.

| Update | Merged |
|---|---|
| k0s, with separate pull requests for patch and minor versions | by hand |
| Fedora version in the `Containerfile`, up to `allowedVersions` | by hand |
| `allowedVersions`, one day after a Fedora release | automatically |
