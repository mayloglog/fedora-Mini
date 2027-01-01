#!/bin/bash
# menuconfig.sh — TUI for editing the Fedora base build configuration (args.sh)
set -euo pipefail

DIALOG=${DIALOG:-whiptail}
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"

# shellcheck disable=SC1090
source "$SCRIPT_DIR/shared.sh"
restore_permissions "$SCRIPT_DIR"

ARGS_FILE="$SCRIPT_DIR/args.sh"
BACKUP_FILE=$(mktemp)
SAVE_CHANGES=false

cp -- "$ARGS_FILE" "$BACKUP_FILE"

cleanup() {
    if [ "$SAVE_CHANGES" != true ]; then
        cp -- "$BACKUP_FILE" "$ARGS_FILE"
    fi
    rm -f "$BACKUP_FILE"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

get() {
    local key="$1"
    (
        # shellcheck disable=SC1090
        source "$ARGS_FILE"
        printf '%s\n' "${!key}"
    )
}

set_val() {
    local key="$1" val="$2"
    local escaped
    escaped=$(printf '%s\n' "$val" | sed 's/[\/&]/\\&/g')
    if grep -q "^export ${key}=" "$ARGS_FILE"; then
        sed -i "s|^export ${key}=.*|export ${key}=\"${escaped}\"|" "$ARGS_FILE"
    else
        printf 'export %s="%s"\n' "$key" "$val" >> "$ARGS_FILE"
    fi
}

inputbox() {
    local title="$1" text="$2" init="$3"
    local rc=0
    result=$($DIALOG --title "$title" --inputbox "$text" 10 60 "$init" 3>&1 1>&2 2>&3) || rc=$?
    return $rc
}

menubox() {
    local title="$1" text="$2"
    shift 2
    local rc=0
    result=$($DIALOG --title "$title" --menu "$text" 0 0 0 "$@" 3>&1 1>&2 2>&3) || rc=$?
    return $rc
}

msg() {
    $DIALOG --title "$1" --msgbox "$2" 0 0
}

edit_os() {
    while true; do
        result=""
        menubox "OS Information" "Select to edit:" \
            "release"  "Fedora release        [$(get TARGET_FEDORA_VERSION)]" \
            "name"     "OS short name         [$(get TARGET_NAME)]" \
            "business" "OS display name       [$(get TARGET_BUSINESS_NAME)]" \
            "version"  "Build version         [$(get TARGET_BUILD_VERSION)]" \
            "back"     "< Back"
        case "$result" in
            release)
                inputbox "Fedora Release" "Release number (e.g. 43) or 'rawhide':" "$(get TARGET_FEDORA_VERSION)" || continue
                set_val TARGET_FEDORA_VERSION "$result" ;;
            name)
                inputbox "OS Short Name" "Lowercase, no spaces/special chars:" "$(get TARGET_NAME)" || continue
                set_val TARGET_NAME "$result" ;;
            business)
                inputbox "OS Display Name" "Business name, no special chars:" "$(get TARGET_BUSINESS_NAME)" || continue
                set_val TARGET_BUSINESS_NAME "$result" ;;
            version)
                inputbox "Build Version" "Version string (e.g. 2.0.0, 2.0.0-beta1):" "$(get TARGET_BUILD_VERSION)" || continue
                set_val TARGET_BUILD_VERSION "$result" ;;
            back|"") return ;;
        esac
    done
}

edit_repos() {
    while true; do
        result=""
        menubox "Repositories" "Select to edit:" \
            "mirror"    "Fedora mirror         [$(get FEDORA_MIRROR)]" \
            "custom"    "Custom DNF repo       [$(get CUSTOM_DNF_REPO)]" \
            "key"       "Custom key URL        [$(get CUSTOM_DNF_KEY_URL)]" \
            "back"      "< Back"
        case "$result" in
            mirror)
                inputbox "Fedora Mirror" "Fedora mirror host URL:" "$(get FEDORA_MIRROR)" || continue
                set_val FEDORA_MIRROR "${result%/}" ;;
            custom)
                inputbox "Custom DNF Repo" "Leave empty to disable:" "$(get CUSTOM_DNF_REPO)" || continue
                set_val CUSTOM_DNF_REPO "${result%/}" ;;
            key)
                inputbox "Custom Key URL" "Full URL of the signing key:" "$(get CUSTOM_DNF_KEY_URL)" || continue
                set_val CUSTOM_DNF_KEY_URL "$result" ;;
            back|"") return ;;
        esac
    done
}

edit_build() {
    while true; do
        result=""
        menubox "Build Options" "Select to edit:" \
            "arch"   "Target architecture   [$(get TARGET_ARCH)]" \
            "cache"  "Keep downloaded .rpm  [$([[ "$(get KEEP_DOWNLOADED_RPMS)" == "1" ]] && printf yes || printf no)]" \
            "cross"  "Allow cross-version   [$([[ "$(get ALLOW_CROSS_VERSION_BUILD)" == "1" ]] && printf yes || printf no)]" \
            "comp"   "SquashFS compression  [$(get SQUASHFS_COMPRESSION)]" \
            "ssh"    "Live SSH access       [$([[ "$(get ENABLE_SSH)" == "1" ]] && printf yes || printf no)]" \
            "back"   "< Back"
        case "$result" in
            arch)
                local choice arch_current
                arch_current=$(get TARGET_ARCH)
                if [[ "$arch_current" == "aarch64" ]]; then
                    choice=$($DIALOG --title "Target Architecture" \
                        --menu "Choose CPU architecture:\nCurrent: $arch_current\n\naarch64 is UEFI only; cross-building needs qemu-user-static." 0 0 2 \
                        "aarch64" "ARM 64-bit (UEFI only)" \
                        "x86_64" "Intel / AMD 64-bit" 3>&1 1>&2 2>&3) || continue
                else
                    choice=$($DIALOG --title "Target Architecture" \
                        --menu "Choose CPU architecture:\nCurrent: $arch_current\n\naarch64 is UEFI only; cross-building needs qemu-user-static." 0 0 2 \
                        "x86_64" "Intel / AMD 64-bit" \
                        "aarch64" "ARM 64-bit (UEFI only)" 3>&1 1>&2 2>&3) || continue
                fi
                set_val TARGET_ARCH "$choice"
                ;;
            cache)
                local yn
                inputbox "Downloaded Package Cache" \
                    "Keep downloaded .rpm files between builds?\n\nCurrent: $([[ "$(get KEEP_DOWNLOADED_RPMS)" == "1" ]] && printf yes || printf no).\nEnter y or n:" \
                    "y" || continue
                yn=$(printf '%s' "$result" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')
                case "$yn" in
                    y|yes) set_val KEEP_DOWNLOADED_RPMS 1 ;;
                    n|no)  set_val KEEP_DOWNLOADED_RPMS 0 ;;
                    *) msg "Invalid input" "Enter y or n." ;;
                esac
                ;;
            cross)
                local yn2
                inputbox "Cross-version Build" \
                    "Allow building a Fedora release different from the host?\n\nEnter y or n:" \
                    "y" || continue
                yn2=$(printf '%s' "$result" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')
                case "$yn2" in
                    y|yes) set_val ALLOW_CROSS_VERSION_BUILD 1 ;;
                    n|no)  set_val ALLOW_CROSS_VERSION_BUILD 0 ;;
                    *) msg "Invalid input" "Enter y or n." ;;
                esac
                ;;
            comp)
                local comp_choice
                comp_choice=$($DIALOG --title "SquashFS Compression" --menu "Choose squashfs compression:" 0 0 4 \
                    "xz"   "xz   - highest ratio, slowest (recommended)" \
                    "zstd" "zstd - good ratio, much faster" \
                    "gzip" "gzip - widest compatibility" \
                    "lzo"  "lzo  - fastest, larger image" 3>&1 1>&2 2>&3) && set_val SQUASHFS_COMPRESSION "$comp_choice"
                ;;
            ssh)
                local ssh_choice ssh_current
                ssh_current=$(get ENABLE_SSH)
                ssh_choice=$($DIALOG --title "Live SSH Access" \
                    --menu "Enable SSH server in the generated Live ISO?\n\nyes: openssh-server + sshd on boot, root password = root\nno : console-only, sshd off, root password empty\n\nCurrent: $ssh_current" 0 0 2 \
                    "y" "yes: enable SSH (root/root)" \
                    "n" "no : console-only, no SSH" 3>&1 1>&2 2>&3) || continue
                case "$ssh_choice" in
                    y) set_val ENABLE_SSH 1 ;;
                    n) set_val ENABLE_SSH 0 ;;
                esac
                ;;
            back|"") return ;;
        esac
    done
}

while true; do
    result=""
    menubox "Fedora Base Build Configuration" "$DIALOG_KEYS_HINT\n\nmake menuconfig — edit args.sh" \
        "custom" "Customize base (name / version / repo key)" \
        "os"     "OS Information" \
        "repos"  "Repositories" \
        "build"  "Build Options" \
        "save"   "Save & Exit" \
        "exit"   "Exit without saving"
    case "$result" in
        custom)
            bash "$SCRIPT_DIR/customize.sh" || continue
            SAVE_CHANGES=true
            msg "Saved" "Custom base configuration saved to args.sh."
            exit 0 ;;
        os)     edit_os ;;
        repos)  edit_repos ;;
        build)  edit_build ;;
        save)
            SAVE_CHANGES=true
            msg "Saved" "Configuration saved to args.sh.\nRun 'make' to build."
            exit 0 ;;
        exit|"")
            exit 0 ;;
    esac
done
