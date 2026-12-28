# Minimal Fedora Live kickstart for aarch64
# The rootfs is built by dnf --installroot, so livemedia-creator's Anaconda
# install stage is skipped. This kickstart is still REQUIRED by lmc in the
# --fs-image ISO stage: it reads the / partition size and checks that
# dracut-live is present. Keep the %packages list in sync with mod 01.
#
# aarch64 Live media is UEFI-only: no BIOS Eltorito image (grub2-pc / i386-pc)
# and no isolinux.cfg. The signed gcdaa64.efi loader comes from the separate
# grub2-efi-aa64-cdboot subpackage, which lorax's efi template copies to
# EFI/BOOT/grubaa64.efi.

lang en_US.UTF-8
keyboard us
timezone UTC --isUtc
authselect --useshadow --passalgo=sha512
rootpw --plaintext root
firewall --disabled
selinux --enforcing
bootloader --location=mbr
network --bootproto=dhcp
clearpart --all --initlabel
# lmc calculates the runtime size from this / partition even when an existing
# --fs-image is supplied; autopart has no explicit partitions and fails it.
# The value is only a size hint for install.img, not a resize of our fs image.
part / --size=2048

# Do not ship a desktop or branding. This is a Fedora base for later
# customization; dracut (not casper) generates the Live initrd.
%packages --nocore --instLangs=en_US
fedora-release
fedora-repos
fedora-gpg-keys
distribution-gpg-keys
kernel-core
kernel-modules
dracut
dracut-config-generic
dracut-live
glibc-langpack-en
lvm2
iproute
NetworkManager
ca-certificates
gnupg2
curl
wget2-wget
procps-ng
findutils
grep
sed
gawk
util-linux
openssh-server
# UEFI-only bootloaders for aarch64. grub2-efi-aa64 requires grub2-tools,
# which provides unicode.pf2; the signed cdboot subpackage provides
# gcdaa64.efi so lorax creates EFI/BOOT.
grub2-efi-aa64
grub2-efi-aa64-modules
grub2-efi-aa64-cdboot
shim-aa64
%end

%post
# Console accounts are created by mods/03-live-account-mod. This kickstart is
# only read by lmc in --fs-image mode, so the rootpw above is not applied.
systemctl enable NetworkManager.service || true
%end
