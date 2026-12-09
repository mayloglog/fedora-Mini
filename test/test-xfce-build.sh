#!/usr/bin/env bash
# test-xfce-build.sh
#
# End-to-end check of the customization workflow:
#   make chroot -> install a minimal XFCE desktop -> make iso -> ISO produced
#
# Run on a Fedora host with passwordless sudo, from anywhere:
#   bash test/test-xfce-build.sh
#
# The test feeds commands non-interactively into the very same chroot that
# `make chroot` opens, so it exercises the real user workflow end to end.
# It never packs anything during the chroot step; `make iso` is the only
# packing point, exactly as in a manual session.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_DIR"

# shellcheck source=../shared.sh
source "$PROJECT_DIR/shared.sh"

# Keep logs and markers next to the test script, while all build paths below
# stay relative to the project root.
RESULT_DIR="$SCRIPT_DIR/test-results"
# /root inside the rootfs is 0700 root:root. The test runs as an unprivileged
# user on the host, so a marker there cannot be stat'ed from outside the
# chroot. Use a world-writable directory that survives until the check below.
MARKER="/var/tmp/.xfce-iso-test-marker"
mkdir -p "$RESULT_DIR"

fail() {
    print_error "$*"
    print_error "TEST FAILED"
    exit 1
}

# ---------- 0. preflight ----------
print_info "Preflight checks..."
[[ "$(id -u)" -ne 0 ]] || fail "Run as a normal user with passwordless sudo, not as root."
os_id="$(. /etc/os-release 2>/dev/null; printf '%s' "${ID:-}")"
[[ "$os_id" == "fedora" ]] || fail "A Fedora host is required (detected: ${os_id:-unknown})."
sudo -n true 2>/dev/null || fail "Passwordless sudo is required so chroot commands are not consumed by a password prompt."
for f in args.sh build.sh makefile shared.sh; do
    [[ -f "$f" ]] || fail "Missing build file: $f"
done
print_ok "Preflight passed."

# ---------- 1. make sure a rootfs exists ----------
if [[ ! -d "new_building_os/etc" ]]; then
    print_info "No rootfs found; creating it with a non-interactive 'make chroot'..."
    printf 'exit\n' | make chroot || fail "Initial rootfs creation failed."
fi
[[ -d "new_building_os/etc" ]] || fail "Rootfs is still missing after bootstrap."
print_ok "Rootfs is available."

# build_rootfs ends with cleanup_live_image(), which deletes the rootfs
# resolv.conf. dnf inside a fresh chroot needs it for DNS, so restore the
# host resolver before installing packages. This mirrors what a manual user
# has to do and keeps the test focused on the chroot -> make iso workflow.
sudo cp -L /etc/resolv.conf "new_building_os/etc/resolv.conf" || fail "Could not restore resolv.conf for the chroot."

# ---------- 2. enter chroot and install minimal XFCE ----------
print_info "Installing minimal XFCE inside the chroot..."

cat > "$RESULT_DIR/install-xfce.sh" <<'EOS'
set -e
# Minimal XFCE group (mandatory packages only), plus a display manager and
# X server so the resulting ISO can reach a graphical login. Fall back to an
# explicit core package list if the group is unavailable on this release.
dnf -y install --setopt=install_weak_deps=False \
    @^xfce-desktop lightdm xorg-x11-server-Xorg \
    || dnf -y install --setopt=install_weak_deps=False \
        xfce4-session xfwm4 xfce4-panel xfdesktop xfce4-settings \
        thunar xfce4-terminal xfce4-appfinder \
        lightdm xorg-x11-server-Xorg
mkdir -p /var/tmp
echo ok > /var/tmp/.xfce-iso-test-marker
EOS

# build.sh intentionally swallows the chroot exit status, so success is
# judged by the marker file left behind inside the rootfs.
{
    cat "$RESULT_DIR/install-xfce.sh"
    printf '\nexit\n'
} | make chroot || true

if [[ ! -f "new_building_os$MARKER" ]]; then
    fail "XFCE installation did not complete. Check the dnf output above."
fi
mv "new_building_os$MARKER" "$RESULT_DIR/xfce-install.marker"
print_ok "Minimal XFCE installed in the chroot."

# ---------- 3. make iso ----------
print_info "Running 'make iso' to repack the customized rootfs..."
make iso || fail "'make iso' failed. See the build output above."
print_ok "'make iso' completed."

# ---------- 4. verify the ISO ----------
shopt -s nullglob
isos=(dist/*.iso)
((${#isos[@]} > 0)) || fail "No ISO was produced in dist/."
iso="${isos[-1]}"
size="$(stat -c %s "$iso")"
(( size > 104857600 )) || fail "ISO looks too small: $size bytes ($iso)."
print_ok "ISO generated: $iso ($(du -h "$iso" | awk '{print $1}'))"

printf '\n'
print_ok "TEST PASSED: chroot -> minimal XFCE -> make iso produced an ISO."
print_info "Logs and markers: $RESULT_DIR"
