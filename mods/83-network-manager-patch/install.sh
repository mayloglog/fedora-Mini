#!/bin/bash

set -e
set -o pipefail
set -u

# Fedora uses NetworkManager by default; there is no netplan layer. Ensure the
# service is enabled and let NM auto-connect with its default DHCP behaviour.
print_ok "Configuring NetworkManager..."
systemctl enable NetworkManager.service >/dev/null 2>&1 || true
install -d -m 0755 /etc/NetworkManager/system-connections
judge "Configure NetworkManager"
