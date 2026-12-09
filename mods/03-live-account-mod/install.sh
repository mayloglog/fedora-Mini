#!/bin/bash

set -e
set -o pipefail
set -u

# `livemedia-creator --fs-image` skips the Anaconda install stage, so the
# rootpw line in minimal.ks is never applied. dnf --installroot also leaves
# the root account locked and creates no Live user. Create explicit console
# accounts so the ISO can be logged into after `make chroot`/`make iso`.
print_ok "Creating Live console accounts..."
dnf install -y --setopt=install_weak_deps=False shadow-utils sudo authselect >/dev/null

# util-linux's login(1) authenticates through PAM, and /etc/pam.d/login
# includes system-auth. authselect ships system-auth as a generated (ghost)
# file, so a bare dnf --installroot rootfs has no PAM stack at all and every
# login fails with "Login incorrect" even when the password is correct.
# minimal.ks's `authselect --useshadow` line is an Anaconda kickstart command
# that is skipped in livemedia-creator --fs-image mode, so configure it here.
# Fedora releases differ on the name of the local-only profile.
profile=""
for candidate in minimal local; do
    if authselect list 2>/dev/null | grep -qw "$candidate"; then
        profile="$candidate"
        break
    fi
done
if [[ -n "$profile" ]] && authselect select "$profile" --force >/dev/null 2>&1; then
    print_ok "PAM stack configured via authselect profile '$profile'"
else
    print_warn "authselect select failed; writing a minimal local PAM stack"
    # Keep the fallback to modules shipped by the base `pam` package only,
    # so it cannot reference pam_pwquality (a separate package) and break auth.
    cat > /etc/pam.d/system-auth <<'EOF'
auth        sufficient                                   pam_unix.so nullok shadow
auth        required                                     pam_deny.so
account     required                                     pam_unix.so
password    sufficient                                   pam_unix.so sha512 shadow nullok
password    required                                     pam_deny.so
session     required                                     pam_unix.so
EOF
    cp /etc/pam.d/system-auth /etc/pam.d/password-auth
fi
[[ -s /etc/pam.d/system-auth ]]
judge "Configure PAM for local shadow authentication"

# Blank passwords are accepted only when pam_unix carries `nullok`. Enforce it
# on both generated stacks so the accounts can log in by just pressing Enter.
for pam_file in /etc/pam.d/system-auth /etc/pam.d/password-auth; do
    [[ -f "$pam_file" ]] || continue
    if ! grep -Eq '^[[:space:]]*(auth|password)[[:space:]]+[^[:space:]]+[[:space:]]+pam_unix\.so[^#]*nullok' "$pam_file"; then
        sed -i --follow-symlinks -E 's/^([[:space:]]*(auth|password)[[:space:]]+[^[:space:]]+[[:space:]]+pam_unix\.so)([[:space:]]|$)/\1 nullok\3/' "$pam_file"
    fi
done

# This is a throwaway Live base image, so both console accounts use an empty
# password. Set a real password here (or via chpasswd) if that is undesirable.
passwd -d root >/dev/null
if ! id fedora >/dev/null 2>&1; then
    useradd -m -G wheel fedora
fi
passwd -d fedora >/dev/null
mkdir -p /etc/sudoers.d
cat > /etc/sudoers.d/10-fedora-live <<'EOF'
fedora ALL=(ALL) NOPASSWD:ALL
EOF
chmod 0440 /etc/sudoers.d/10-fedora-live
judge "Create Live console accounts"
