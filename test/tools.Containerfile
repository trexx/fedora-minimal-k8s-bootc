# What "./build.sh check" and "./build.sh test" run in: the same virtual machine, firmware and TPM
# emulator on every computer.
ARG BASE
FROM ${BASE}
# /root is a link to a directory that only exists on an installed system.
ENV HOME=/tmp
RUN dnf -y --setopt=install_weak_deps=False install \
      qemu-system-x86-core qemu-img edk2-ovmf swtpm-tools ShellCheck pykickstart helm \
    && dnf clean all
