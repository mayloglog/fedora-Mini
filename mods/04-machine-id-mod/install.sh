#!/bin/bash

set -e
set -o pipefail
set -u

print_ok "Configuring machine id..."
# systemd-machine-id-setup is part of systemd, always present in a Fedora root.
systemd-machine-id-setup
install -d /var/lib/dbus
if [ -f /etc/machine-id ]; then
    ln -fs /etc/machine-id /var/lib/dbus/machine-id
fi
judge "Configure machine id"
