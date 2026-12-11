#!/bin/bash

set -e
set -o pipefail
set -u

# `livemedia-creator --fs-image` skips the Anaconda install stage, so the
# rootpw line in minimal.ks is never applied. dnf --installroot also leaves
# the root account locked and creates no Live user. Configure the console
# accounts and PAM here.
#
# The Live user is deliberately NOT created at build time. It is created at
# boot by create-live-user.service, so `useradd -m` copies /etc/skel into a
# fresh home directory on every boot (the rootfs is a read-only squashfs
# overlaid in RAM). This matches how casper/livesys work on other Live
# distributions and makes /etc/skel customization take effect.
print_ok "Creating Live console account configuration..."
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
judge "Allow empty passwords in PAM"

# This is a throwaway Live base image, so root uses an empty password.
passwd -d root >/dev/null

# Drop any legacy build-time Live account. Its home data is left untouched,
# but the account and its sudo grant are removed so only the boot-time
# `liveuser` remains usable.
if id fedora >/dev/null 2>&1; then
    userdel fedora >/dev/null 2>&1 || true
fi
rm -f /etc/sudoers.d/10-fedora-live
judge "Remove legacy build-time Live account"

# The boot-time service creates liveuser with `useradd -m`, which copies
# /etc/skel. A home directory already present in the image would make useradd
# skip that copy, so make sure none is baked into the squashfs.
if [[ -e /home/liveuser ]]; then
    print_warn "Removing stale /home/liveuser so boot-time useradd can populate it from /etc/skel"
    rm -rf /home/liveuser
fi
mkdir -p /etc/skel

# Static sudo grant: references the user by name, so it can live in the image
# even though the account itself is created later at boot.
mkdir -p /etc/sudoers.d
cat > /etc/sudoers.d/10-liveuser-live <<'EOF'
liveuser ALL=(ALL) NOPASSWD:ALL
EOF
chmod 0440 /etc/sudoers.d/10-liveuser-live
judge "Create Live sudo grant for liveuser"

# The boot-time account creator. Runs before any display manager so autologin
# never points at a user that does not exist yet.
mkdir -p /usr/local/sbin
cat > /usr/local/sbin/create-live-user <<'EOF'
#!/bin/bash
set -e

# Idempotent: the rootfs overlay is fresh on every boot, but a persistent
# overlay or a manual re-run must not create the account twice.
if id liveuser >/dev/null 2>&1; then
    exit 0
fi

# Some display managers only allow passwordless autologin for members of this
# group. Create the groups here so the script works with or without a DM.
groupadd -f wheel
groupadd -f autologin

# -m is the key: it copies /etc/skel into the new home directory.
useradd -m -G wheel,autologin liveuser

# Empty password, paired with `nullok` in the PAM stacks configured above.
passwd -d liveuser

# Under SELinux, a home directory created at boot may inherit a wrong label.
if command -v restorecon >/dev/null 2>&1; then
    restorecon -R -F /home/liveuser >/dev/null 2>&1 || true
fi
EOF
chmod 0755 /usr/local/sbin/create-live-user

cat > /etc/systemd/system/create-live-user.service <<'EOF'
[Unit]
Description=Create transient Live user (liveuser)
After=local-fs.target
Before=display-manager.service systemd-user-sessions.service getty@.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/create-live-user

[Install]
WantedBy=multi-user.target
EOF
systemctl enable create-live-user.service >/dev/null 2>&1 || true
judge "Enable boot-time Live user creation service"
