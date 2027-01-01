#!/bin/bash

set -e
set -o pipefail
set -u
export HOME=/root
# These files are copied into the chroot immediately before this script runs.
# shellcheck disable=SC1091
source /root/mods/shared.sh
# shellcheck disable=SC1091
source /root/mods/args.sh

print_ok "Building variables for mods:"
echo "TARGET_ARCH=$TARGET_ARCH"
echo "TARGET_FEDORA_VERSION=$TARGET_FEDORA_VERSION"
echo "TARGET_NAME=$TARGET_NAME"
echo "TARGET_BUSINESS_NAME=$TARGET_BUSINESS_NAME"
echo "TARGET_BUILD_VERSION=$TARGET_BUILD_VERSION"
echo "ENABLE_SSH=$ENABLE_SSH"

for mod in "$SCRIPT_DIR"/*; do
    if [[ -d "$mod" && -f "$mod/install.sh" ]]; then
        print_info "Processing mod: $mod"
        (
            cd "$mod" && \
            chmod +x install.sh && \
            bash "$mod/install.sh"
        )
    fi
done
