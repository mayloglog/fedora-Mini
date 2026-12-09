#!/bin/bash

set -e
set -o pipefail
set -u

# `livemedia-creator --fs-image` skips the Anaconda install stage, so the
# rootpw line in minimal.ks is never applied. dnf --installroot also leaves
# the root account locked and creates no Live user. Create explicit console
# accounts so the ISO can be logged into after `make chroot`/`make iso`.
print_ok "Creating Live console accounts..."
dnf install -y --setopt=install_weak_deps=False shadow-utils sudo >/dev/null
printf 'root:root\n' | chpasswd
if ! id fedora >/dev/null 2>&1; then
    useradd -m -G wheel fedora
fi
printf 'fedora:fedora\n' | chpasswd
mkdir -p /etc/sudoers.d
cat > /etc/sudoers.d/10-fedora-live <<'EOF'
fedora ALL=(ALL) NOPASSWD:ALL
EOF
chmod 0440 /etc/sudoers.d/10-fedora-live
judge "Create Live console accounts"
