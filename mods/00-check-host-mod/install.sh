#!/bin/bash

set -e
set -o pipefail
set -u

print_ok "Checking chroot environment..."
if [ "$(id -u)" -ne 0 ]; then
    print_error "This script should be run as 'root'"
    exit 1
fi
judge "Check host environment"
