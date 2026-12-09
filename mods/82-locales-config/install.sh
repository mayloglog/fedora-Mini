#!/bin/bash

set -e
set -o pipefail
set -u

# Fedora ships prebuilt locale data as glibc-langpack-* packages; no
# locale-gen step is needed. mod 01 installs glibc-langpack-en explicitly.
print_ok "Verifying en_US locale data..."
if ! locale -a 2>/dev/null | grep -qi '^en_US\.utf8$'; then
    dnf install -y --setopt=install_weak_deps=False glibc-langpack-en
fi
judge "Verify en_US.UTF-8 locale"

print_ok "Setting system locale to en_US.UTF-8..."
printf 'LANG=en_US.UTF-8\n' > /etc/locale.conf
judge "Set system locale"
