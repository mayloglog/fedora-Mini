#!/bin/bash

set -e
set -o pipefail
set -u

print_ok "Setting up hostname..."
echo "$TARGET_NAME" > /etc/hostname
judge "Set up hostname to $TARGET_NAME"
