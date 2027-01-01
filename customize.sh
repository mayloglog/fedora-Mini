#!/bin/bash
# Terminal dialog for customizing the minimal Fedora Live base.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
ARGS_FILE="$SCRIPT_DIR/args.sh"
KEY_FILE="$SCRIPT_DIR/keys/custom-repo-key.asc"
DIALOG=${DIALOG:-whiptail}

# shellcheck disable=SC1090
source "$SCRIPT_DIR/shared.sh"
restore_permissions "$SCRIPT_DIR"

for tool in "$DIALOG" curl gpg; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        printf 'Missing required tool: %s\n' "$tool" >&2
        exit 1
    fi
done

BACKUP_FILE="$SCRIPT_DIR/.customize-args.$$"
cp -- "$ARGS_FILE" "$BACKUP_FILE"
SAVED_CHANGES=false

cleanup() {
    if [ "$SAVED_CHANGES" != true ]; then
        cp -- "$BACKUP_FILE" "$ARGS_FILE"
    fi
    rm -f "$BACKUP_FILE" "$SCRIPT_DIR/.customize-key-raw.$$" "$SCRIPT_DIR/.customize-key-clean.$$" 2>/dev/null || true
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
    local key="$1" val="$2" escaped
    escaped=$(printf '%s\n' "$val" | sed 's/[\/&]/\\&/g')
    if grep -q "^export ${key}=" "$ARGS_FILE"; then
        sed -i "s|^export ${key}=.*|export ${key}=\"${escaped}\"|" "$ARGS_FILE"
    else
        printf 'export %s="%s"\n' "$key" "$val" >> "$ARGS_FILE"
    fi
}

msg() {
    "$DIALOG" --title "$1" --msgbox "$2" 0 0
}

inputbox() {
    local title="$1" text="$2" init="$3"
    local rc=0
    result=$("$DIALOG" --title "$title" --inputbox "$text" 10 72 "$init" 3>&1 1>&2 2>&3) || rc=$?
    return $rc
}

menu_choice() {
    local title="$1" text="$2"
    shift 2
    local rc=0
    result=$("$DIALOG" --title "$title" --menu "$text" 14 78 2 "$@" 3>&1 1>&2 2>&3) || rc=$?
    return $rc
}

find_key_url() {
    local server="$1" name="$2" candidate raw cleaned
    local candidates=(
        "$server/artifacts/certs/$name.asc"
        "$server/artifacts/certs/$name"
        "$server/artifacts/certs/custom.asc"
        "$server/rpm-key.asc"
        "$server/public.key"
        "$server/gpg.key"
        "$server/key.asc"
    )
    raw="$SCRIPT_DIR/.customize-key-raw.$$"
    cleaned="$SCRIPT_DIR/.customize-key-clean.$$"
    for candidate in "${candidates[@]}"; do
        if curl -fsSL --max-time 20 "$candidate" -o "$raw" 2>/dev/null \
            && gpg --batch --show-keys "$raw" >/dev/null 2>&1; then
            # Keep ASCII-armored keys as-is; dearmor binary keys.
            if grep -q 'BEGIN PGP PUBLIC KEY BLOCK' "$raw" 2>/dev/null; then
                cp -- "$raw" "$cleaned"
            elif gpg --batch --yes --dearmor --output "$cleaned" "$raw" 2>/dev/null; then
                :
            else
                cp -- "$raw" "$cleaned"
            fi
            mkdir -p "$SCRIPT_DIR/keys"
            cp -- "$cleaned" "$KEY_FILE"
            chmod 0644 "$KEY_FILE"
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    return 1
}

msg "Custom Fedora Base" "$DIALOG_KEYS_HINT\n\nEnter the identity of the generated ISO.\nLeave the custom repo URL empty to use Fedora repositories only."

inputbox "System name" "Lowercase system name:" "$(get TARGET_NAME)" || exit 0
name=$(printf '%s' "$result" | tr -d '[:space:]')

inputbox "Display name" "Name shown in the boot menu and ISO metadata:" "$(get TARGET_BUSINESS_NAME)" || exit 0
display=$(printf '%s' "$result" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
[[ -n "$display" ]] || display="$name"

inputbox "System version" "Version string:" "$(get TARGET_BUILD_VERSION)" || exit 0
version=$(printf '%s' "$result" | tr -d '[:space:]')

inputbox "Fedora release" " Fedora release number (e.g. 43) or 'rawhide':" "$(get TARGET_FEDORA_VERSION)" || exit 0
release=$(printf '%s' "$result" | tr -d '[:space:]')

# Target architecture. Put this before the repo steps because aarch64 uses a
# separate kickstart (minimal-aarch64.ks), UEFI-only bootloaders and, on a
# non-aarch64 host, qemu-user-static for chroot execution.
arch_current=$(get TARGET_ARCH)
arch_text="Choose the CPU architecture of the generated ISO.\nCurrent: $arch_current\n\nx86_64: BIOS + UEFI (default)\naarch64: UEFI only; cross-building needs qemu-user-static."
if [[ "$arch_current" == "aarch64" ]]; then
    menu_choice "Target Architecture" "$arch_text" \
        aarch64 "ARM 64-bit (UEFI only, aarch64)" \
        x86_64 "Intel / AMD 64-bit (x86_64)" || exit 0
else
    menu_choice "Target Architecture" "$arch_text" \
        x86_64 "Intel / AMD 64-bit (x86_64)" \
        aarch64 "ARM 64-bit (UEFI only, aarch64)" || exit 0
fi
arch_value="$result"

# Update channel. Mirrors other distros' stable/testing/unstable concept.
# stable is listed first so it is whiptail's highlighted default; the saved
# choice is shown in the prompt so a later re-run is not surprising.
menu_choice "Update Channel" \
    "Choose the Fedora repository channel.\n\nCurrent: $(get FEDORA_CHANNEL)\n\nstable  : released tree + stable updates (default, recommended)\ntesting : also enable the updates-testing repo\nrawhide : rolling development tree (may break)." \
    stable  "released updates only - recommended" \
    testing "released + updates-testing repo" \
    rawhide "rolling development tree (may break)" || exit 0
channel_value="$result"

# The rawhide channel always pairs with release 'rawhide': a rawhide repo does
# not exist for numbered releases, and dnf --releasever must match it.
if [[ "$channel_value" == "rawhide" ]]; then
    release="rawhide"
fi

inputbox "Custom DNF repo" "Custom signed repo base URL (empty = Fedora only):" "$(get CUSTOM_DNF_REPO)" || exit 0
server=$(printf '%s' "$result" | tr -d '[:space:]')
server=${server%/}

inputbox "Downloaded Package Cache" \
    "Keep downloaded .rpm files between builds?\n\nRecommended: y. An interrupted build can reuse downloaded packages.\n\nEnter y or n (default: y):" \
    "y" || exit 0
case "$(printf '%s' "$result" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')" in
    y|yes) keep_value=1 ;;
    n|no)  keep_value=0 ;;
    *) msg "Invalid input" "Enter y or n."; exit 1 ;;
esac

host_release=unknown
if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    host_release=$(. /etc/os-release && printf '%s' "${VERSION_ID:-unknown}")
fi
inputbox "Cross-version Build" \
    "Allow building a Fedora release different from this machine's?\n\nThis machine's Fedora release: $host_release\n\nEnter y or n (default: y):" \
    "y" || exit 0
case "$(printf '%s' "$result" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')" in
    y|yes) cross_value=1 ;;
    n|no)  cross_value=0 ;;
    *) msg "Invalid input" "Enter y or n."; exit 1 ;;
esac

menu_choice "SquashFS Compression" \
    "Choose the squashfs compression used by lorax.\n\nxz gives the smallest image (slowest); zstd/gzip/lzo are faster but larger." \
    xz   "xz   - highest ratio, slowest (recommended)" \
    zstd "zstd - good ratio, much faster" \
    gzip "gzip - widest compatibility" \
    lzo  "lzo  - fastest, larger image" || exit 0
comp_value="$result"

# Live SSH access. Enabling it installs openssh-server, enables sshd at boot
# and sets root password to "root" (same convention as arch-mini).
ssh_current=$(get ENABLE_SSH)
ssh_text="Enable SSH server in the generated Live ISO?\n\nyes: openssh-server + sshd on boot, root password = root\nno : console-only, sshd off, root password empty\n\nCurrent: $ssh_current"
if [[ "$ssh_current" == "1" ]]; then
    menu_choice "Live SSH Access" "$ssh_text" \
        y "yes: enable SSH (root/root)" \
        n "no : console-only, no SSH" || exit 0
else
    menu_choice "Live SSH Access" "$ssh_text" \
        n "no : console-only, no SSH (default)" \
        y "yes: enable SSH (root/root)" || exit 0
fi
ssh_value=$([[ "$result" == "y" ]] && printf 1 || printf 0)

if [[ ! "$name" =~ ^[a-z0-9][a-z0-9._-]*$ ]]; then
    msg "Invalid system name" "Use lowercase letters, digits, dot, underscore or hyphen."
    exit 1
fi
display_re='^[A-Za-z0-9][A-Za-z0-9 ._-]*$'
if [[ ! "$display" =~ $display_re ]]; then
    msg "Invalid display name" "Use letters, digits, spaces, dot, underscore or hyphen."
    exit 1
fi
if [[ ! "$version" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]]; then
    msg "Invalid version" "Use letters, digits, dot, underscore, plus or hyphen."
    exit 1
fi
if [[ ! "$release" =~ ^([0-9]+|rawhide)$ ]]; then
    msg "Invalid Fedora release" "Use a release number (e.g. 43) or 'rawhide'."
    exit 1
fi
if [[ -n "$server" && ! "$server" =~ ^https?://[^[:space:]]+$ ]]; then
    msg "Invalid repo URL" "Enter an http:// or https:// URL, or leave it empty."
    exit 1
fi

key_url=""
if [[ -n "$server" ]]; then
    if ! key_url=$(find_key_url "$server" "$name"); then
        msg "Repo key not found" \
            "No signing key was found at the usual URLs under:\n$server\n\nUpdate the repo URL or place the key manually before building."
        exit 1
    fi
fi

set_val TARGET_ARCH "$arch_value"
set_val TARGET_NAME "$name"
set_val TARGET_BUSINESS_NAME "$display"
set_val TARGET_BUILD_VERSION "$version"
set_val TARGET_FEDORA_VERSION "$release"
set_val FEDORA_CHANNEL "$channel_value"
set_val CUSTOM_DNF_REPO "$server"
set_val CUSTOM_DNF_KEY_URL "$key_url"
set_val CUSTOM_DNF_REPO_PATH "artifacts/$name"
set_val KEEP_DOWNLOADED_RPMS "$keep_value"
set_val ALLOW_CROSS_VERSION_BUILD "$cross_value"
set_val SQUASHFS_COMPRESSION "$comp_value"
set_val ENABLE_SSH "$ssh_value"

SAVED_CHANGES=true
cache_text=$([[ "$keep_value" == "1" ]] && printf 'yes' || printf 'no')
cross_text=$([[ "$cross_value" == "1" ]] && printf 'yes' || printf 'no')
ssh_desc=$([[ "$ssh_value" == "1" ]] && printf 'yes (root/root)' || printf 'no (console only)')
if [[ -n "$key_url" ]]; then
    msg "Configuration saved" \
        "System: $display ($name) $version\nArchitecture: $arch_value\nFedora release: $release\nChannel: $channel_value\nCustom repo: $server\nKey imported from:\n$key_url\nKeep .rpm cache: $cache_text\nAllow cross-version: $cross_text\nSquashFS compression: $comp_value\nLive SSH: $ssh_desc"
else
    msg "Configuration saved" \
        "System: $display ($name) $version\nArchitecture: $arch_value\nFedora release: $release\nChannel: $channel_value\nRepo: Fedora only\nKeep .rpm cache: $cache_text\nAllow cross-version: $cross_text\nSquashFS compression: $comp_value\nLive SSH: $ssh_desc"
fi
