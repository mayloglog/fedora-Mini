#!/bin/bash

set -e
set -o pipefail
set -u

wait_network

# The minimal Fedora payload is installed by mod 01. This module only adds
# hardware discovery helpers useful in a generic Live environment.
print_ok "Installing Fedora Live hardware discovery helpers..."
dnf install -y --setopt=install_weak_deps=False \
    dmidecode \
    pciutils \
    usbutils \
    open-vm-tools
judge "Install Fedora Live hardware discovery helpers"
