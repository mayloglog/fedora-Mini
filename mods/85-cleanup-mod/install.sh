#!/bin/bash

set -e
set -o pipefail
set -u

# File-cleanup commands live only in clean_all.sh so downloaded RPMs and build
# artifacts survive every build. These are image-finalization steps only.

print_ok "Truncating machine id..."
truncate -s 0 /etc/machine-id 2>/dev/null || true
truncate -s 0 /var/lib/dbus/machine-id 2>/dev/null || true
judge "Truncate machine id"

# sshd enable/disable and root password are decided by mods/04-ssh-mod from
# ENABLE_SSH (default off: console-only). Do not disable sshd here unconditionally.

# dnf --installroot does not apply systemd presets, so no getty is enabled in
# the minimal rootfs. The ISO then boots to graphical.target but never shows
# a login prompt, which looks like a hang. Enable a local console login and a
# serial console for headless/VM debugging. This is harmless when a display
# manager is installed later: it owns tty1, and getty remains a fallback.
systemctl enable getty@tty1.service >/dev/null 2>&1 || true
systemctl enable serial-getty@ttyS0.service >/dev/null 2>&1 || true
judge "Enable Live console getty services"

export HISTSIZE=0
