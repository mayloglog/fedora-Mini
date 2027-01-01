#!/usr/bin/env bash
# test-cinnamon-build.sh
#
# End-to-end check of the Cinnamon customization workflow:
#   make chroot -> install Cinnamon desktop -> make iso -> ISO produced
#
# Run on a Fedora host with passwordless sudo, from anywhere:
#   bash test/test-cinnamon-build.sh
#
# Package selection follows the cinnamon*.desktop entries in the reference
# desktop set (D:\GitHub\asdgfsa): only the packages providing the Exec
# commands from those entries are installed explicitly. Anything dnf pulls
# in as a dependency is allowed; no unrelated application packages are added.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_DIR"

# shellcheck source=../shared.sh
source "$PROJECT_DIR/shared.sh"

# Logs stay next to the test script; build paths below are project-root based.
RESULT_DIR="$SCRIPT_DIR/test-results"
# /root inside the rootfs is 0700 root:root, so the unprivileged host user
# cannot stat a marker there. Use world-writable /var/tmp instead.
MARKER="/var/tmp/.cinnamon-iso-test-marker"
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

# build_rootfs() ends with cleanup_live_image(), which deletes the rootfs
# resolv.conf. dnf inside the chroot needs it for DNS.
sudo cp -L /etc/resolv.conf "new_building_os/etc/resolv.conf" || fail "Could not restore resolv.conf for the chroot."

# ---------- 2. install Cinnamon in the chroot ----------
print_info "Installing Cinnamon inside the chroot..."

cat > "$RESULT_DIR/install-cinnamon.sh" <<'EOS'
set -e

# Exec commands extracted from the cinnamon*.desktop entries of the reference
# desktop set: cinnamon.desktop, cinnamon-wayland.desktop,
# cinnamon-settings.desktop, cinnamon-settings-*.desktop,
# cinnamon-color-panel.desktop, cinnamon-network-panel.desktop,
# cinnamon-wacom-panel.desktop, cinnamon-keyboard-display.desktop,
# cinnamon-killer-daemon.desktop, cinnamon-menu-editor.desktop,
# cinnamon-onscreen-keyboard.desktop, cinnamon-screenshot.desktop.
commands="cinnamon cinnamon-launcher cinnamon-settings cinnamon-screenshot cinnamon-killer-daemon cinnamon-dbus-command cinnamon-keyboard-display cinnamon-menu-editor"

# Resolve each command to the RPM that owns it instead of guessing package
# names. Only these packages are installed explicitly; dnf may of course pull
# in whatever they depend on (display manager, D-Bus, etc.).
# Install by PACKAGE NAME only: dnf provides can return a NEVRA from a
# different repo per command (e.g. cinnamon-6.8.4 from updates vs
# cinnamon-6.7.9^unstable from fedora), which makes dnf refuse the
# transaction. Passing just the name lets dnf pick one consistent version.
pkgs=""
missing=""
for cmd in $commands; do
    nevra="$(dnf -q provides "*/$cmd" 2>/dev/null | awk -F' : ' '/^[A-Za-z0-9][^ ]* : /{print $1; exit}')"
    if [ -z "$nevra" ]; then
        printf 'WARNING: no package provides %s in this Fedora release; skipping\n' "$cmd" >&2
        missing="$missing $cmd"
        continue
    fi
    pkg="$(printf '%s' "$nevra" | sed -E 's/-[0-9][^-]*-[^-]+(\.[^.]+)?$//')"
    printf 'Exec command %s -> %s (%s)\n' "$cmd" "$nevra" "$pkg"
    case " $pkgs " in
        *" $pkg "*) ;;
        *) pkgs="$pkgs $pkg" ;;
    esac
done

if [ -z "$pkgs" ]; then
    echo "No Cinnamon packages could be resolved" >&2
    exit 1
fi

# Keep weak dependencies enabled: Cinnamon relies on them for its settings
# panels and translations. This is not the XFCE minimal-group install.
dnf -y install $pkgs
printf '%s\n' "$pkgs" > /var/tmp/cinnamon-resolved-packages.txt

# LightDM has no .desktop entry in the reference set and was not pulled in as
# a dependency, so the first ISO booted straight to a text console. Install
# it explicitly; dnf brings in its greeter and X dependencies as needed.
dnf -y install lightdm
command -v lightdm >/dev/null

# Provide pam_systemd.so so the LightDM session registers with systemd-logind.
# Without it Cinnamon's built-in polkit agent fails to register ("Failed to
# register Polkit Agent"), and Nemo's "Open as Root" (pkexec) has no
# authentication agent to prompt with. systemd-pam is not pulled in as a
# dependency, so install it explicitly.
dnf -y install systemd-pam
test -f /usr/lib64/security/pam_systemd.so

# Core desktop commands must exist. Commands skipped above because their
# provider is absent in this release are only warned about, not failed.
command -v cinnamon >/dev/null
command -v cinnamon-settings >/dev/null
for cmd in $commands; do
    case "$missing" in
        *" $cmd "*) continue ;;
    esac
    command -v "$cmd" >/dev/null || { printf 'missing command: %s\n' "$cmd" >&2; exit 1; }
done
test -f /usr/share/xsessions/cinnamon.desktop

# dnf --installroot does not apply systemd presets.
systemctl enable dbus.socket dbus-daemon.service polkit.service >/dev/null 2>&1 || true
systemctl enable --force lightdm.service >/dev/null 2>&1 || true
systemctl --global enable dbus.socket dbus-daemon.service >/dev/null 2>&1 || true

# Autologin into the Cinnamon session. The `liveuser` account is created at
# boot by create-live-user.service (mods/03), which also adds it to the
# wheel/autologin groups, so no user/group setup is needed here.
mkdir -p /etc/lightdm/lightdm.conf.d
cat > /etc/lightdm/lightdm.conf.d/50-autologin.conf <<'EOF'
[Seat:*]
autologin-user=liveuser
autologin-user-timeout=0
autologin-session=cinnamon
EOF

printf 'LANG=zh_CN.UTF-8\n' > /etc/locale.conf

# Refresh the rootfs to the latest packages available in the repos. Put this
# last so the kernel/modules match what `make iso` will pack and re-initrd.
# sudo is installed by mods/03, and root can run it inside the chroot.
sudo dnf -y update

mkdir -p /var/tmp
echo ok > /var/tmp/.cinnamon-iso-test-marker
EOS

# build.sh swallows the chroot exit status, so the marker file is the source
# of truth for success.
{
    cat "$RESULT_DIR/install-cinnamon.sh"
    printf '\nexit\n'
} | make chroot || true

if [[ ! -f "new_building_os$MARKER" ]]; then
    fail "Cinnamon installation did not complete. Check the dnf output above."
fi
mv "new_building_os$MARKER" "$RESULT_DIR/cinnamon-install.marker"
if [[ -f "new_building_os/var/tmp/cinnamon-resolved-packages.txt" ]]; then
    mv "new_building_os/var/tmp/cinnamon-resolved-packages.txt" "$RESULT_DIR/"
fi
print_ok "Cinnamon installed in the chroot."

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
print_ok "TEST PASSED: chroot -> Cinnamon -> make iso produced an ISO."
print_info "Logs and markers: $RESULT_DIR"
