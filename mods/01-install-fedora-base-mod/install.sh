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
#
# livemedia-creator's x86.tmpl calls `grub2-mkimage -d <imgutils>/usr/lib/grub/
# i386-pc ...` to build the BIOS Eltorito image. imgutils copies those modules
# out of THIS rootfs, so without grub2-pc (-> grub2-pc-modules) the step fails
# with "cannot open .../usr/lib/grub/i386-pc/moddep.lst".
#
# For UEFI, x86.tmpl only includes efi.tmpl (which creates EFI/BOOT, grafted
# unconditionally by xorrisofs) when boot/efi/EFI/*/gcd*.efi exists in the
# rootfs. Fedora 45 ships that signed loader in the separate *-cdboot
# subpackage, which is NOT pulled in by grub2-efi-x64. Install it explicitly;
# grub2-efi-x64 itself requires grub2-tools, which provides unicode.pf2.
# aarch64 is UEFI-only (no grub2-pc / BIOS Eltorito); it needs the aa64 EFI
# packages plus the signed gcdaa64.efi from grub2-efi-aa64-cdboot.
case "${TARGET_ARCH:-x86_64}" in
    x86_64)
        bootloader_pkgs=(grub2-pc grub2-efi-x64 grub2-efi-x64-modules grub2-efi-x64-cdboot shim-x64)
        ;;
    aarch64)
        bootloader_pkgs=(grub2-efi-aa64 grub2-efi-aa64-modules grub2-efi-aa64-cdboot shim-aa64)
        ;;
    *)
        bootloader_pkgs=()
        print_warn "Unknown TARGET_ARCH '${TARGET_ARCH:-unset}': no GRUB/UEFI bootloader packages installed"
        ;;
esac

# Guard the package architecture inside the chroot too: under qemu-user-static
# `uname -m` normally reports the target arch, but forcing it when they differ
# prevents accidentally installing host-architecture RPMs.
dnf_arch_args=()
if [[ "$(uname -m 2>/dev/null || printf 'x86_64')" != "${TARGET_ARCH:-x86_64}" ]]; then
    dnf_arch_args=("--forcearch=${TARGET_ARCH}")
fi

dnf install -y "${dnf_arch_args[@]}" --setopt=install_weak_deps=False \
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
    util-linux \
    "${bootloader_pkgs[@]}"
judge "Install minimal Fedora base"
