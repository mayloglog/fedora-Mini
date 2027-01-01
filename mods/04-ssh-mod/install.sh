#!/bin/bash
# Configure SSH access in the Live rootfs according to ENABLE_SSH.
# Runs inside apply_mods() for both `make` (full build) and `make chroot`;
# `make iso` reuses the already-configured rootfs and only repacks it.
set -e
set -o pipefail
set -u

# ENABLE_SSH is sourced from /root/mods/args.sh by install_all_mods.sh, which
# receives the host value through apply_mods()'s explicit env list (mods run
# inside chroot and cannot see host environment variables otherwise).
# 1 (y) = openssh-server + sshd on boot + root/root;
# 0 (n, default) = console-only, no sshd, empty root password.
if [[ "${ENABLE_SSH:-0}" != "1" ]]; then
    print_info "SSH disabled (ENABLE_SSH=0): keeping a console-only system"
    # A reused rootfs may have been built with SSH enabled: undo all of it so
    # "n" is authoritative regardless of what the previous build did.
    passwd -d root >/dev/null 2>&1 || true
    for unit in sshd.service sshd.socket; do
        systemctl disable "$unit" >/dev/null 2>&1 || true
        systemctl stop "$unit" >/dev/null 2>&1 || true
    done
    for f in /etc/ssh/sshd_config.d/*.conf; do
        [[ -f "$f" ]] || continue
        sed -i -e '/PermitRootLogin/d' -e '/PasswordAuthentication/d' "$f"
    done
    if [[ -f /etc/ssh/sshd_config ]]; then
        sed -i -e '/PermitRootLogin/d' -e '/PasswordAuthentication/d' /etc/ssh/sshd_config
    fi
    print_ok "SSH disabled: sshd off, root password empty"
    exit 0
fi

# 1. Install openssh-server if missing. The kickstart lists it, but a reused
#    older rootfs may predate it. Ensure static DNS is available in chroot.
if ! rpm -q openssh-server >/dev/null 2>&1; then
    if ! grep -Eq '^[[:space:]]*nameserver' /etc/resolv.conf 2>/dev/null; then
        printf 'nameserver 223.5.5.5\nnameserver 8.8.8.8\n' > /etc/resolv.conf
    fi
    dnf install -y --setopt=install_weak_deps=False openssh-server >/dev/null || {
        echo "[FAILED] install openssh-server" >&2; exit 1;
    }
    print_ok "Install openssh-server"
else
    print_ok "openssh-server already installed"
fi

# 2. root password. mod 03 clears it for console login, but sshd refuses an
#    empty password, so set the documented default ("root"). Numeric ordering
#    guarantees this mod runs after 03-live-account-mod.
printf 'root:root\n' | chpasswd >/dev/null 2>&1 || {
    echo "[FAILED] set root password" >&2; exit 1;
}
print_ok "Set root password to 'root'"

# 3. Allow root password login. OpenSSH uses the FIRST effective value and the
#    main config Includes sshd_config.d/*.conf at the top, so clear overrides
#    in drop-ins first, then delete+append on the main config file.
mkdir -p /etc/ssh/sshd_config.d
for f in /etc/ssh/sshd_config.d/*.conf; do
    [[ -f "$f" ]] || continue
    sed -i -e '/PermitRootLogin/d' -e '/PasswordAuthentication/d' "$f"
done
[[ -f /etc/ssh/sshd_config ]] || printf '' > /etc/ssh/sshd_config
sed -i -e '/PermitRootLogin/d' -e '/PasswordAuthentication/d' /etc/ssh/sshd_config
if [[ -n "$(tail -c 1 /etc/ssh/sshd_config)" ]]; then
    printf '\n' >> /etc/ssh/sshd_config
fi
printf 'PermitRootLogin yes\n' >> /etc/ssh/sshd_config
printf 'PasswordAuthentication yes\n' >> /etc/ssh/sshd_config
print_ok "Configure sshd (PermitRootLogin yes, PasswordAuthentication yes)"

# 4. Enable sshd at boot. Do NOT use --now: systemd is not PID 1 in chroot.
#    cleanup_live_image() in build.sh removes baked-in host keys so they are
#    regenerated on each boot.
systemctl enable sshd.service >/dev/null 2>&1 || {
    echo "[FAILED] enable sshd.service" >&2; exit 1;
}
print_ok "Enable sshd.service at boot"

# 4b. If firewalld is installed in this rootfs, permanently allow SSH in the
#     default zone so connections are not rejected once firewalld is enabled.
#     firewall-offline-cmd edits the zone XML on disk (no daemon needed in
#     chroot); --add-service is idempotent. Skip silently when firewalld is
#     absent (the minimal base image does not install it).
if command -v firewall-offline-cmd >/dev/null 2>&1; then
    firewall-offline-cmd --add-service=ssh >/dev/null 2>&1 || true
    print_ok "Allow SSH in firewalld"
fi

# 5. Show effective config in the build log (non-fatal).
sshd -T 2>/dev/null | grep -iE '^(permitrootlogin|passwordauthentication) ' || true
