#!/bin/bash
# install.sh -- install the fedora-Mini Calamares installer INTO A ROOTFS.
# Run this against new_building_os/ from the Fedora build host, either:
#   (a) after `make chroot` (rootfs mounted), or
#   (b) from inside a live chroot as: bash /root/calamares-bundle/install.sh
#
# It installs the Calamares packages, copies config + helper scripts to their
# system paths, and creates a single desktop launcher. Then run `make iso`.
#
# Usage:
#   bash install.sh                                   # inside a chroot (auto-detected)
#   bash install.sh --live                            # install into the current Live system (preview)
#   sudo bash calamares/install.sh /path/to/new_building_os
#   sudo bash calamares/install.sh --in-chroot        # from inside the chroot
set -euo pipefail

BUNDLE_DIR="$(cd "$(dirname "$0")" && pwd)"
log()  { printf '\033[1;32m[install]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; exit 1; }

# --- 0. normalize CRLF -> LF in the whole bundle ----------------------------
# Bundle files are often edited on Windows. A CRLF install.sh itself fails at
# the shebang before this code can run; run `make fix-perms` first in that case.
if grep -rlq $'\r' "$BUNDLE_DIR"; then
    log "normalizing CRLF -> LF in $BUNDLE_DIR"
    find "$BUNDLE_DIR" -type f -exec sed -i 's/\r$//' {} + || die "failed to normalize line endings"
fi

IN_CHROOT=0
ROOTFS=""
ARG="${1:-}"
if [[ "$ARG" == "--live" ]]; then
    IN_CHROOT=1
    ROOTFS="/"
    [[ $EUID -eq 0 ]] || die "run as root"
elif [[ -z "$ARG" || "$ARG" == "--in-chroot" ]]; then
    if [[ -z "$ARG" ]]; then
        root_id="$(stat -c '%d:%i' / 2>/dev/null || true)"
        pid1_root_id="$(stat -c '%d:%i' /proc/1/root 2>/dev/null || true)"
        [[ -n "$root_id" && -n "$pid1_root_id" && "$root_id" != "$pid1_root_id" ]] || \
            die "not inside a chroot; for host mode pass the rootfs path: sudo bash $0 <rootfs-dir>"
    fi
    IN_CHROOT=1
    ROOTFS="/"
    [[ $EUID -eq 0 ]] || die "run as root inside the chroot"
else
    ROOTFS="$ARG"
    [[ -d "$ROOTFS" ]] || die "usage: $0 [<rootfs-dir> | --in-chroot]"
    [[ $EUID -eq 0 ]] || die "please run with sudo"
    ROOTFS="$(cd "$ROOTFS" && pwd)"
fi

# --- 0b. detect distro ------------------------------------------------------
# /etc/os-release is authoritative. Calamares requires componentName, the
# branding directory name and settings.conf `branding:` to match.
detect_distro() {
    local osrel="${ROOTFS%/}/etc/os-release"
    local id=""
    if [[ -f "$osrel" ]]; then
        id="$(sed -n 's/^ID=//p' "$osrel" | head -1 | tr -d '"')"
    fi
    if [[ "${id,,}" == "fedora" ]]; then
        BRAND="fedora-mini"
    else
        die "cannot detect Fedora: expected ID=fedora in $osrel"
    fi
    log "detected distro: fedora (branding: $BRAND)"
}
detect_distro

# --- 1. install Calamares + filesystem tools --------------------------------
# KPMCore only lists a filesystem in the manual partitioner when its mkfs tool
# exists. dosfstools (FAT32 -> EFI System Partition), xfsprogs, btrfs-progs are
# optional dependencies of kpmcore; without them fat32 disappears from the GUI.
# parted is used by calamares-final for the BIOS+GPT bios_grub safety net;
# rsync and squashfs-tools are used by calamares-before to unpack the nested
# Fedora Live image (ISO:/LiveOS/squashfs.img -> LiveOS/rootfs.img).
CALAMARES_PKGS="calamares kpmcore dosfstools e2fsprogs xfsprogs btrfs-progs parted rsync squashfs-tools"
log "installing calamares package + filesystem tools ($CALAMARES_PKGS)"
if (( IN_CHROOT )); then
    dnf -y install $CALAMARES_PKGS || die "dnf install $CALAMARES_PKGS failed (check repos / network)"
else
    chroot "$ROOTFS" /bin/bash -lc "dnf -y install $CALAMARES_PKGS" || \
        die "dnf install $CALAMARES_PKGS failed in $ROOTFS (check repos / network)"
fi

# Guard against a partial install: without mkfs.fat KPMCore hides FAT32;
# without parted calamares-final cannot add bios_grub on a BIOS+GPT disk;
# without unsquashfs/rsync calamares-before cannot unpack the Live rootfs.
for tool in mkfs.fat parted rsync unsquashfs grub2-install grub2-mkconfig dracut; do
    if (( IN_CHROOT )); then
        command -v "$tool" >/dev/null || die "$tool missing after dnf install"
    else
        found=0
        for p in "$ROOTFS/usr/bin/$tool" "$ROOTFS/usr/sbin/$tool" "$ROOTFS/bin/$tool" "$ROOTFS/sbin/$tool"; do
            if [[ -x "$p" ]]; then
                found=1
                break
            fi
        done
        (( found )) || die "$tool missing in $ROOTFS after dnf install"
    fi
done

# --- 2. copy configuration -------------------------------------------------
copy_tree() {
    local src="$1" dst="$2"
    if (( IN_CHROOT )); then
        mkdir -p "$dst"; cp -a "$src/." "$dst/"
    else
        mkdir -p "$ROOTFS$dst"
        cp -a "$src/." "$ROOTFS$dst/"
    fi
}

log "copying /etc/calamares config + branding ($BRAND)"
copy_tree "$BUNDLE_DIR" /etc/calamares

if (( IN_CHROOT )); then
    CAL_CONF_DIR="/etc/calamares"
else
    CAL_CONF_DIR="$ROOTFS/etc/calamares"
fi
# Do not ship the installer bundle's own install.sh / README inside /etc/calamares.
rm -f "$CAL_CONF_DIR/install.sh" "$CAL_CONF_DIR/README.md"
rm -rf "$CAL_CONF_DIR/branding"/*
mkdir -p "$CAL_CONF_DIR/branding/$BRAND"
cp -a "$BUNDLE_DIR/branding/fedora-mini/branding.desc" "$CAL_CONF_DIR/branding/$BRAND/branding.desc"
cp -a "$BUNDLE_DIR/branding/fedora-mini/icon.svg" "$CAL_CONF_DIR/branding/$BRAND/icon.svg"
sed -i "s/^branding: .*/branding: $BRAND/" "$CAL_CONF_DIR/settings.conf"

# --- 3. copy helper scripts ------------------------------------------------
log "copying helper scripts to /usr/local/bin"
for s in calamares-before calamares-final; do
    if (( IN_CHROOT )); then
        install -m 0755 "$BUNDLE_DIR/scripts/$s" "/usr/local/bin/$s"
    else
        install -m 0755 "$BUNDLE_DIR/scripts/$s" "$ROOTFS/usr/local/bin/$s"
    fi
done

# --- 4. single desktop launcher --------------------------------------------
# On a minimal Live ISO, pkexec/calamares_polkit frequently fails to launch the
# installer from the desktop (no polkit authentication agent, or liveuser has a
# blank password that polkit refuses). liveuser already has NOPASSWD sudoers,
# so launch via a small sudo wrapper that forwards the X session variables
# through `sudo env` (no SETENV sudoers tag required).
log "creating sudo launch wrapper and single desktop launcher"
if (( IN_CHROOT )); then
    APP_DIR="/usr/share/applications"
    BIN_DIR="/usr/local/bin"
else
    APP_DIR="$ROOTFS/usr/share/applications"
    BIN_DIR="$ROOTFS/usr/local/bin"
fi
mkdir -p "$BIN_DIR"
cat > "$BIN_DIR/fedora-mini-install" <<'EOF'
#!/bin/bash
# Launch Calamares as root from the liveuser desktop session without polkit.
# Pass X session variables via `sudo env` so no SETENV sudoers tag is needed.
env_args=()
for v in DISPLAY XAUTHORITY XDG_RUNTIME_DIR DBUS_SESSION_BUS_ADDRESS \
         XDG_SESSION_TYPE XDG_CURRENT_DESKTOP; do
    val="${!v:-}"
    [[ -n "$val" ]] && env_args+=("$v=$val")
done
[[ -n "${DISPLAY:-}" ]] || env_args+=(DISPLAY=:0)
[[ -n "${XAUTHORITY:-}" ]] || env_args+=(XAUTHORITY=/home/liveuser/.Xauthority)
exec sudo /usr/bin/env "${env_args[@]}" /usr/bin/calamares "$@"
EOF
chmod 0755 "$BIN_DIR/fedora-mini-install"

DESKTOP_FILE="[Desktop Entry]
Type=Application
Name=Install Linux
Comment=Install Linux to disk
Exec=/usr/local/bin/fedora-mini-install
Icon=system-installer
Terminal=false
Categories=System;
"
mkdir -p "$APP_DIR"
rm -f "$APP_DIR/fedora-mini-install.desktop"
printf '%s' "$DESKTOP_FILE" > "$APP_DIR/calamares.desktop"

if [[ "$ARG" == "--live" ]]; then
    log "done. Launch 'Install Linux' from the desktop, or run: pkexec calamares"
else
    log "done. Now run: make iso  (then boot the ISO and click 'Install Linux')"
fi
