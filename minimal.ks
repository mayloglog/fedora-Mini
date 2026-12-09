# Minimal Fedora Live kickstart
# Used by livemedia-creator's install stage when BOOTSTRAP_MODE=lmc.
# It also documents the package set installed by mod 01 in the default
# dnf --installroot mode. Keep the %packages list in sync with mod 01.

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
autopart --type=plain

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
%end

%post
# The Live user is created by dracut/anaconda at boot time; no image-specific
# identity is baked into the rootfs here.
systemctl enable NetworkManager.service || true
%end
