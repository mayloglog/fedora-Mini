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

# The Live image must not expose an SSH listener merely because the payload
# carries openssh-server (Fedora unit name is sshd, not ssh).
for unit in sshd.service sshd.socket; do
    if [[ -e "/etc/systemd/system/$unit" ]] \
        || [[ -e "/run/systemd/system/$unit" ]] \
        || [[ -e "/usr/lib/systemd/system/$unit" ]]; then
        systemctl disable "$unit" >/dev/null 2>&1 || true
    fi
done
judge "Disable Live Secure Shell listeners"

export HISTSIZE=0
