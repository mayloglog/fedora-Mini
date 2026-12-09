#!/bin/bash

set -e
set -o pipefail
set -u
SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
export SCRIPT_DIR
# shellcheck disable=SC1091
source "$SCRIPT_DIR/args.sh"

function clean_all() {
    echo "Cleaning up..."

    # Release any lingering cache bind mount BEFORE touching the chroot tree:
    # rm -rf through a live mount would delete the host-side RPM cache.
    local archives
    for root in new_building_os; do
        archives="$SCRIPT_DIR/$root/var/cache/dnf"
        mountpoint -q "$archives" 2>/dev/null || continue
        sudo umount "$archives" 2>/dev/null || sudo umount -lf "$archives" 2>/dev/null || true
    done

    # Preserve downloaded RPMs before removing the chroot, so a `make clean`
    # after a failed build does not discard downloaded packages.
    if [[ "${KEEP_DOWNLOADED_RPMS:-0}" == "1" ]]; then
        sudo mkdir -p "$DNF_CACHE_DIR"
        find "$SCRIPT_DIR/new_building_os/var/cache/dnf" -type f -name '*.rpm' \
            -exec cp -a -n -t "$DNF_CACHE_DIR" {} + 2>/dev/null || true
        echo "[CLEAN] Preserved downloaded .rpm files in $DNF_CACHE_DIR"
    fi

    for sub in sys proc dev run; do
        sudo umount "$SCRIPT_DIR/new_building_os/$sub" 2>/dev/null || \
            sudo umount -lf "$SCRIPT_DIR/new_building_os/$sub" 2>/dev/null || true
    done

    sudo rm -rf "$SCRIPT_DIR/new_building_os" || true
    sudo rm -rf "$SCRIPT_DIR/image" || true
    sudo rm -rf "$SCRIPT_DIR/fsimg" || true
    rm -rf "$SCRIPT_DIR/lorax-templates" || true
    rm -f "$SCRIPT_DIR"/*.iso || true
}

cd "$SCRIPT_DIR"
clean_all
