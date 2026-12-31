#!/usr/bin/env bash
# Build, publish and package the fedora-minimal bootc image.
#
#   ./build.sh check     check the scripts and settings, in seconds and without the image
#   ./build.sh build     build the image from the Containerfile; bootc lint runs as its last step
#   ./build.sh rechunk   re-layer :latest into :chunked for efficient bootc upgrades
#   ./build.sh test      start :chunked in virtual machines: unlocking, upgrades, attacks, Cilium.
#                        Needs /dev/kvm, 3 GB of free memory and 15 GB of disk space. Names after
#                        "test" run only those tests, such as "./build.sh test upgrade"
#   ./build.sh push      push :chunked, the tag the installed host upgrades from
#   ./build.sh iso       build the Anaconda ISO from :chunked using config.toml -> output/bootiso/
#   ./build.sh all       all of the above, in order
#
# Every step runs podman under sudo: the image build needs capabilities and /dev/fuse, and
# rechunk and the ISO builder work on root's container storage. "sudo podman login ghcr.io"
# is a prerequisite for push. IMAGE and PODMAN_SECURITY_OPT can be overridden in the environment,
# and so can PUBLISHED, the image that "test" upgrades from.
set -euo pipefail

IMAGE="${IMAGE:-ghcr.io/trexx/fedora-minimal-bootc}"
PUBLISHED="${PUBLISHED:-ghcr.io/trexx/fedora-minimal-bootc:chunked}"
BIB="quay.io/centos-bootc/bootc-image-builder:latest"
TOOLS="localhost/fedora-minimal-test-tools"
OTHER_KERNEL="localhost/fedora-minimal-other-kernel"

cd "$(dirname "$0")"

# The Fedora base, taken from the Containerfile so the two cannot drift.
BASE="$(sed -n 's/^FROM \([^ ]*\) AS builder$/\1/p' Containerfile)"
[ -n "$BASE" ] || { echo "no builder base image found in Containerfile" >&2; exit 1; }

# Attach a terminal to the long-running steps when there is one, for progress output; stay
# usable from cron or CI when there is not.
tty=()
[ -t 0 ] && tty=(-it)

tools() {
  local log
  log="$(sudo podman build --build-arg BASE="${BASE}" -t "${TOOLS}" -f test/tools.Containerfile test 2>&1)" \
    || { echo "$log" >&2; return 1; }
}

check() {
  tools
  sudo podman run --rm --security-opt label=disable -v .:/src:ro -w /src "${TOOLS}" python3 -B test/check.py
}

build() {
  # --pull=newer fetches the current base. On a machine with a build cache, a new base is also what
  # makes the package install rerun; CI starts without a cache, so it picks up Fedora updates every
  # time.
  # The SELinux label lets the builder stage run rpm-ostree under the host's policy. It means
  # nothing on a host without SELinux, such as the GitHub runner, where CI sets label=disable.
  sudo podman build --pull=newer \
    --cap-add=all --security-opt="${PODMAN_SECURITY_OPT:-label=type:container_runtime_t}" --device /dev/fuse \
    -t "${IMAGE}:latest" .
  # The tag moves daily, so record which base this build used.
  echo "Built from $(sudo podman image inspect --format '{{index .RepoDigests 0}}' "${BASE}")"
}

rechunk() {
  sudo podman run --rm "${tty[@]}" --privileged -v /var/lib/containers:/var/lib/containers \
    "${BASE}" /usr/libexec/bootc-base-imagectl rechunk "${IMAGE}:latest" "${IMAGE}:chunked"
}

image_checks() {
  local files units bad
  sudo podman run --rm "${IMAGE}:chunked" bootc --version

  # The build copies files/ with --no-preserve=ownership.
  mapfile -t files < <(cd files && find . -type f | sed 's|^\.||')
  bad="$(sudo podman run --rm "${IMAGE}:chunked" stat -c '%u:%g %n' "${files[@]}" | grep -v '^0:0 ' || true)"
  [ -z "$bad" ] || { printf 'files not owned by root:root in the image:\n%s\n' "$bad" >&2; return 1; }

  mapfile -t units < <(cd files && find ./usr/lib/systemd/system -maxdepth 1 -type f -printf '%f\n')
  sudo podman run --rm "${IMAGE}:chunked" systemd-analyze verify --man=no "${units[@]}"
}

# For downloads. ghcr.io sometimes answers that a layer does not exist when it does, and podman does
# not try again after that. It does keep the layers it already has.
retry() {
  local try
  for try in {1..10}; do
    "$@" && return
    echo "attempt ${try} failed: $*" >&2
    sleep 10
  done
  return 1
}

# make_disk IMAGE LAYOUT FILE GROUP  Installs IMAGE on a disk for the tests, in volume group GROUP.
make_disk() {
  sudo podman run --rm --privileged --pid=host --security-opt label=type:unconfined_t \
    -v /dev:/dev -v /var/lib/containers:/var/lib/containers -v ./test:/test:ro -v ./output/test:/work \
    "$1" bash /test/make-disk.sh "$2" "/work/$3" "$4" /work/key.pub "$(< output/test/passphrase)"
}

# A disk, and one that pretends to be it.
make_disk_and_fake() {
  make_disk "${IMAGE}:chunked" encrypted encrypted.raw test_new
  make_disk "${IMAGE}:chunked" fake fake.raw test_new
}

# The images that the tests upgrade to.
make_archives() {
  sudo podman build --build-arg IMAGE="${IMAGE}:chunked" -t "${OTHER_KERNEL}" \
    -f test/other-kernel.Containerfile test
  sudo podman save -q --format oci-archive -o output/test/new.oci "${IMAGE}:chunked"
  sudo podman save -q --format oci-archive -o output/test/other-kernel.oci "${OTHER_KERNEL}"
}

# The console logs stay; the rest is several GB.
clean_up_tests() {
  sudo find output/test -mindepth 1 -maxdepth 1 ! -name '*.log' -exec rm -rf {} +
  sudo podman rmi -f "${OTHER_KERNEL}" > /dev/null
}

vm_tests() {
  local dir=output/test published job jobs=() failed=
  [ -e /dev/kvm ] || { echo "this computer cannot run virtual machines: no /dev/kvm" >&2; return 1; }
  sudo rm -rf "$dir"
  mkdir -p "$dir"
  trap clean_up_tests EXIT
  tools
  image_checks

  # By digest, because pulling the tag would replace the image under test.
  published="$(retry sudo podman run --rm "${BASE}" skopeo inspect --format '{{.Digest}}' "docker://${PUBLISHED}")"
  published="${PUBLISHED%:*}@${published}"
  retry sudo podman pull -q "$published" > /dev/null

  ssh-keygen -q -t ed25519 -N '' -C test -f "$dir/key"
  printf %s 'throwaway"4821' > "$dir/passphrase"
  make_disk_and_fake &> "$dir/make-encrypted.log" & jobs+=($!)
  make_disk "${IMAGE}:chunked" plain-root plain-root.raw test_plain &> "$dir/make-plain-root.log" & jobs+=($!)
  make_disk "$published" encrypted published.raw test_published &> "$dir/make-published.log" & jobs+=($!)
  make_archives &> "$dir/make-archives.log" & jobs+=($!)
  for job in "${jobs[@]}"; do wait "$job" || failed=1; done
  [ -z "$failed" ] || { tail -n 30 "$dir"/make-*.log >&2; return 1; }

  sudo podman run --rm --device /dev/kvm --security-opt label=disable --pids-limit=-1 \
    -v ./test:/test:ro -v "./$dir":/work "${TOOLS}" python3 -B /test/vm.py /work "$@"
}

push() {
  sudo podman push "${IMAGE}:chunked"
}

iso() {
  mkdir -p output
  sudo podman run --rm "${tty[@]}" --privileged --pull=newer \
    --security-opt label=type:unconfined_t \
    -v ./config.toml:/config.toml:ro -v ./output:/output \
    -v /var/lib/containers/storage:/var/lib/containers/storage \
    "${BIB}" --type anaconda-iso --target-arch amd64 --rootfs xfs "${IMAGE}:chunked"
}

usage() {
  sed -n '2,/^set -euo/{/^set -euo/!s/^# \{0,1\}//p}' "$0" >&2
  exit 2
}

case "${1:-}" in
  check|build|rechunk|push|iso) "$1" ;;
  test) vm_tests "${@:2}" ;;
  all) check; build; rechunk; vm_tests; push; iso ;;
  *) usage ;;
esac
