# The image under test with Fedora's previous kernel, for an upgrade that changes the kernel.
ARG IMAGE
FROM ${IMAGE}
RUN set -eux; \
    modules=$(echo /usr/lib/modules/*); \
    current=$(rpm -q --qf '%{EVR}' kernel-core); \
    other=$(dnf -q repoquery --qf '%{evr}\n' kernel-core | sort -uV | grep -vxF "$current" | tail -n 1); \
    [ -n "$other" ]; \
    rpm -e --nodeps $(rpm -qa 'kernel*' | grep -F "$current"); \
    rm -rf "$modules"; \
    dnf -y --setopt=install_weak_deps=False install \
      "kernel-core-$other" "kernel-modules-core-$other" "kernel-modules-$other"; \
    modules=$(echo /usr/lib/modules/*); \
    mkdir /var/roothome; \
    dracut --force "$modules/initramfs.img" "${modules##*/}"; \
    rm -rf /var/roothome /boot/*
