#!/bin/bash
set -e
set -o pipefail
set -u
#==========================
# Install minimal Fedora base packages
#==========================

print_ok "Installing the minimal Fedora base and Live boot essentials..."
# Keep this payload deliberately small: the generated ISO is a Fedora base
# for later customization, not a branded desktop distribution.
# Fedora Live media boots with dracut + dmsquash-live (not casper).
# dracut-config-generic keeps the initrd hardware-agnostic instead of binding
# it to this build host, equivalent to MODULES=most on initramfs-tools.
dnf install -y --setopt=install_weak_deps=False \
    fedora-release \
    fedora-repos \
    fedora-gpg-keys \
    distribution-gpg-keys \
    kernel-core \
    kernel-modules \
    dracut \
    dracut-config-generic \
    dracut-live \
    lvm2 \
    iproute \
    NetworkManager \
    ca-certificates \
    gnupg2 \
    curl \
    wget2-wget \
    procps-ng \
    findutils \
    grep \
    sed \
    gawk \
    util-linux
judge "Install minimal Fedora base"
