#!/bin/bash

#==========================
# Set up the environment
#==========================
set -e
set -o pipefail
set -u
SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
export SCRIPT_DIR

source "$SCRIPT_DIR/shared.sh"
restore_permissions "$SCRIPT_DIR"
source "$SCRIPT_DIR/args.sh"

# Fixed, generic ISO volume label. It is referenced by the dracut-generated
# grub config as root=live:CDLABEL=<label>, so it must not collide with the
# user-supplied system name or with kernel parameters.
LIVE_MEDIA_LABEL="FEDORA_LIVE"

case "$TARGET_ARCH" in
    x86_64|aarch64) ;;
    *)
        print_error "Unsupported target architecture: $TARGET_ARCH"
        echo "Supported: x86_64, aarch64" >&2
        exit 1
        ;;
esac

# HOST_ARCH is the architecture of the kernels/binaries this script runs on.
# When building for another architecture, dnf needs --forcearch so the target
# rootfs gets aarch64 (or x86_64) RPMs rather than the host's native packages,
# and chroot execution requires qemu-user-static + binfmt_misc. On a native
# build DNF_FORCEARCH_ARG stays empty, leaving the original dnf command intact.
HOST_ARCH="$(uname -m 2>/dev/null || printf 'x86_64')"
DNF_FORCEARCH_ARG=()
if [[ "$HOST_ARCH" != "$TARGET_ARCH" ]]; then
    DNF_FORCEARCH_ARG=("--forcearch=$TARGET_ARCH")
    print_warn "Cross-architecture build: host $HOST_ARCH -> target $TARGET_ARCH (requires qemu-user-static + binfmt_misc)"
fi

# lorax reads a kickstart even in --fs-image mode; keep per-architecture
# bootloader lists in sync with mods/01-install-fedora-base-mod.
case "$TARGET_ARCH" in
    x86_64)  KICKSTART_FILE="$SCRIPT_DIR/minimal.ks" ;;
    aarch64) KICKSTART_FILE="$SCRIPT_DIR/minimal-aarch64.ks" ;;
esac

LIVE_ROOT="$SCRIPT_DIR/new_building_os"
FSIMG="$SCRIPT_DIR/fsimg/rootfs.img"
LMC_RESULT="$SCRIPT_DIR/lmc-result"
BUILD_DATE=$(TZ="UTC" date +"%y%m%d%H%M")

#==========================
# Signal / mount bookkeeping
#==========================
function bind_signal() {
    print_ok "Bind signal..."
    trap umount_on_exit EXIT
    judge "Bind signal"
}

function mount_rpm_cache() {
    local root="$1" cache="$2"
    [[ "${KEEP_DOWNLOADED_RPMS:-0}" == "1" ]] || return 0
    local cachedir="$root/var/cache/dnf"
    sudo mkdir -p "$cachedir" "$cache"
    mountpoint -q "$cachedir" 2>/dev/null && return 0
    print_ok "Binding RPM cache $cache -> $cachedir"
    sudo mount --bind "$cache" "$cachedir"
    judge "Bind RPM cache"
}

function umount_rpm_cache() {
    local root="$1"
    local cachedir="$root/var/cache/dnf"
    mountpoint -q "$cachedir" 2>/dev/null || return 0
    sudo umount "$cachedir" 2>/dev/null || sudo umount -lf "$cachedir" 2>/dev/null || true
}

# Feed previously downloaded RPMs into a fresh root before bootstrap. dnf's
# own download cache is not shared across --installroot runs, so this copy is
# what makes an interrupted build resumable. The bind mount installed later by
# mount_rpm_cache covers the mod stage.
function restore_rpm_cache() {
    local root="$1" src="$2"
    [[ "${KEEP_DOWNLOADED_RPMS:-0}" == "1" ]] || return 0
    [[ -d "$src" ]] || return 0
    sudo mkdir -p "$root/var/cache/dnf"
    sudo find "$src" -type f -name '*.rpm' \
        -exec cp -a -n -t "$root/var/cache/dnf" {} + 2>/dev/null || true
}

# Safety copy before any deletion: keep downloaded RPMs that may have been
# fetched inside the chroot without the bind mount (older roots, manual runs).
function preserve_rpm_cache() {
    local root="$1" dest="$2"
    [[ "${KEEP_DOWNLOADED_RPMS:-0}" == "1" ]] || return 0
    [[ -d "$root/var/cache/dnf" ]] || return 0
    sudo mkdir -p "$dest"
    sudo find "$root/var/cache/dnf" -type f -name '*.rpm' \
        -exec cp -a -n -t "$dest" {} + 2>/dev/null || true
}

function cleanup_live_image() {
    local root="$SCRIPT_DIR/new_building_os"
    preserve_rpm_cache "$root" "$DNF_CACHE_DIR" || true

    print_ok "Removing builder-only files before exporting the Live payload..."

    # Runtime state and host-specific files must not ship inside the ISO.
    # Never delete the bind-mounted RPM cache here.
    sudo find "$root/var/log" -mindepth 1 -delete 2>/dev/null || true
    sudo find "$root/tmp" -mindepth 1 -delete 2>/dev/null || true
    sudo rm -f "$root/root/.bash_history" "$root/root/.config/mimeapps.list" 2>/dev/null || true
    sudo rm -rf "$root/root/.cache" 2>/dev/null || true
    sudo find "$root/etc/ssh" -maxdepth 1 \
        \( -name 'ssh_host_*_key' -o -name 'ssh_host_*_key.pub' \) \
        -delete 2>/dev/null || true
    # Bootstrap copied the host resolver into the root; Live boot regenerates it.
    sudo rm -f "$root/etc/resolv.conf" "$root/etc/localtime" 2>/dev/null || true

    judge "Clean builder-only files before export"
}

function prepare_iso_directory() {
    print_ok "Creating output directories..."
    # livemedia-creator refuses to start when --resultdir already exists;
    # it creates that directory itself. Never pre-create it here.
    mkdir -p "$SCRIPT_DIR/image" "$SCRIPT_DIR/dist" "$SCRIPT_DIR/fsimg"
    sudo rm -rf "$LMC_RESULT"
    judge "Create output directories"
}

#==========================
# Rootfs bootstrap
#==========================
function configure_fedora_repos() {
    local root="$1"
    local channel="${FEDORA_CHANNEL:-stable}"
    print_ok "Setting up Fedora DNF repositories (channel: $channel) in $root..."
    sudo mkdir -p "$root/etc/yum.repos.d"

    # $releasever / $basearch are substituted by dnf --releasever at run time;
    # escaping them here keeps the literal variables inside the .repo file so
    # cross-version builds resolve against the target release, not the host.
    local mirror="${FEDORA_MIRROR:-https://mirrors.fedoraproject.org}"
    local gpgkey="file:///usr/share/distribution-gpg-keys/fedora/RPM-GPG-KEY-fedora-\$releasever-primary"

    case "$channel" in
        rawhide)
            # Rolling development tree. No -updates repo exists for rawhide;
            # the metalink repo name is the literal "rawhide" and the signing
            # key is the rawhide-primary symlink from distribution-gpg-keys.
            sudo tee "$root/etc/yum.repos.d/fedora.repo" > /dev/null <<EOF
[fedora-rawhide]
name=Fedora Rawhide - \$basearch
metalink=${mirror%/}/metalink?repo=rawhide&arch=\$basearch
enabled=1
gpgcheck=1
gpgkey=file:///usr/share/distribution-gpg-keys/fedora/RPM-GPG-KEY-fedora-rawhide-primary
EOF
            ;;
        stable|testing)
            # Both released channels start from fedora + stable updates.
            sudo tee "$root/etc/yum.repos.d/fedora.repo" > /dev/null <<EOF
[fedora]
name=Fedora \$releasever - \$basearch
metalink=${mirror%/}/metalink?repo=fedora-\$releasever&arch=\$basearch
enabled=1
gpgcheck=1
gpgkey=$gpgkey

[updates]
name=Fedora \$releasever - \$basearch - Updates
metalink=${mirror%/}/metalink?repo=updates-released-f\$releasever&arch=\$basearch
enabled=1
gpgcheck=1
gpgkey=$gpgkey
EOF
            if [[ "$channel" == "testing" ]]; then
                # Use a unique repo id/file name: the fedora-repos package
                # ships updates-testing.repo with enabled=0, which would
                # otherwise override an identically named section on install.
                sudo tee "$root/etc/yum.repos.d/channel-testing.repo" > /dev/null <<EOF
[fedora-mini-updates-testing]
name=Fedora \$releasever - \$basearch - Test Updates (channel)
metalink=${mirror%/}/metalink?repo=updates-testing-f\$releasever&arch=\$basearch
enabled=1
gpgcheck=1
gpgkey=$gpgkey
EOF
            fi
            ;;
        *)
            print_error "Unknown Fedora channel: $channel (expected stable|testing|rawhide)"
            return 1
            ;;
    esac

    if [[ -n "${CUSTOM_DNF_REPO:-}" ]]; then
        local key_file="${CUSTOM_DNF_KEY_FILE:-$SCRIPT_DIR/keys/custom-repo-key.asc}"
        if [[ ! -f "$key_file" && -n "${CUSTOM_DNF_KEY_URL:-}" ]]; then
            print_ok "Downloading custom repo signing key..."
            curl --fail --show-error --location "$CUSTOM_DNF_KEY_URL" -o "$key_file"
            chmod 0644 "$key_file"
        fi
        if [[ ! -f "$key_file" ]]; then
            print_error "Custom repo key not found: $key_file"
            return 1
        fi
        sudo mkdir -p "$root/etc/pki/rpm-gpg"
        sudo cp "$key_file" "$root/etc/pki/rpm-gpg/custom-repo-key.asc"
        sudo rpm --root "$root" --import "$key_file" >/dev/null 2>&1 || true
        sudo tee "$root/etc/yum.repos.d/custom.repo" > /dev/null <<EOF
[custom]
name=Custom Repository
baseurl=${CUSTOM_DNF_REPO%/}/${CUSTOM_DNF_REPO_PATH:-artifacts/$TARGET_NAME}
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/custom-repo-key.asc
EOF
        judge "Add custom DNF repository"
    else
        print_ok "No custom DNF repo configured; using Fedora repositories only."
    fi
}

function bootstrap_rootfs() {
    local root="$LIVE_ROOT"
    print_ok "Bootstrapping Fedora $TARGET_FEDORA_VERSION ($TARGET_ARCH) in $root..."
    sudo mkdir -p "$root/etc/pki/rpm-gpg"
    # dnf --installroot resolves DNS from the target root's resolv.conf.
    sudo cp /etc/resolv.conf "$root/etc/resolv.conf" 2>/dev/null || true
    # A Fedora host already carries several release keys; copying them avoids
    # a --nogpgcheck bootstrap in the common same-version case.
    sudo cp /etc/pki/rpm-gpg/RPM-GPG-KEY-fedora-* "$root/etc/pki/rpm-gpg/" 2>/dev/null || true
    configure_fedora_repos "$root"

    if [[ "${KEEP_DOWNLOADED_RPMS:-0}" == "1" ]]; then
        restore_rpm_cache "$root" "$DNF_CACHE_DIR"
        print_ok "Restored cached .rpm files into the root"
    fi

    # util-linux supplies mount for mount_chroot_fs before any mod runs;
    # systemd supplies systemd-machine-id-setup used by mod 04.
    local -a base_pkgs=(
        fedora-release fedora-repos fedora-gpg-keys distribution-gpg-keys dnf rpm
        systemd util-linux ca-certificates curl wget2-wget
    )
    if ! sudo dnf --installroot="$root" \
        --releasever="$TARGET_FEDORA_VERSION" \
        "${DNF_FORCEARCH_ARG[@]}" \
        --setopt=install_weak_deps=False -y \
        install "${base_pkgs[@]}"; then
        print_warn "GPG-verified bootstrap failed; retrying once with --nogpgcheck to install the keyring"
        sudo dnf --installroot="$root" \
            --releasever="$TARGET_FEDORA_VERSION" \
            "${DNF_FORCEARCH_ARG[@]}" \
            --setopt=install_weak_deps=False --nogpgcheck -y \
            install "${base_pkgs[@]}"
    fi

    # Newer Fedora repos point gpgkey at /usr/share/distribution-gpg-keys, but
    # some tooling still looks in /etc/pki/rpm-gpg. Provide a compatibility
    # symlink so both paths resolve for the target release.
    sudo mkdir -p "$root/etc/pki/rpm-gpg"
    sudo ln -sf \
        "/usr/share/distribution-gpg-keys/fedora/RPM-GPG-KEY-fedora-$TARGET_FEDORA_VERSION-primary" \
        "$root/etc/pki/rpm-gpg/RPM-GPG-KEY-fedora-$TARGET_FEDORA_VERSION-primary"
    judge "Bootstrap Fedora rootfs"
}

function mount_chroot_fs() {
    print_ok "Mounting /dev /run /proc /sys /dev/pts for the rootfs..."
    sudo mount --bind /dev "$LIVE_ROOT/dev"
    sudo mount --bind /run "$LIVE_ROOT/run"
    sudo chroot "$LIVE_ROOT" mount none -t proc /proc
    sudo chroot "$LIVE_ROOT" mount none -t sysfs /sys
    sudo chroot "$LIVE_ROOT" mount none -t devpts /dev/pts
    judge "Mount chroot filesystems"
}

function apply_mods() {
    print_ok "Copying mods into the rootfs..."
    sudo mkdir -p "$LIVE_ROOT/root/mods"
    sudo cp -r "$SCRIPT_DIR/mods/." "$LIVE_ROOT/root/mods/"
    sudo cp "$SCRIPT_DIR/args.sh" "$LIVE_ROOT/root/mods/args.sh"
    sudo cp "$SCRIPT_DIR/shared.sh" "$LIVE_ROOT/root/mods/shared.sh"

    print_warn "============================================"
    print_warn "   The following will run in chroot ENV!"
    print_warn "============================================"
    # sudo chroot drops the caller's environment; pass the resolved build
    # variables explicitly so the copied args.sh does not fall back to its
    # built-in defaults (e.g. 43 instead of the CI-selected release).
    sudo chroot "$LIVE_ROOT" /usr/bin/env \
        TARGET_ARCH="$TARGET_ARCH" \
        TARGET_FEDORA_VERSION="$TARGET_FEDORA_VERSION" \
        TARGET_NAME="$TARGET_NAME" \
        TARGET_BUSINESS_NAME="$TARGET_BUSINESS_NAME" \
        TARGET_BUILD_VERSION="$TARGET_BUILD_VERSION" \
        ENABLE_SSH="$ENABLE_SSH" \
        /root/mods/install_all_mods.sh -
    print_warn "============================================"
    print_warn "   chroot ENV execution completed!"
    print_warn "============================================"
    judge "Run install_all_mods.sh in new_building_os"
    sleep 5
}

function build_rootfs() {
    bootstrap_rootfs
    mount_chroot_fs
    mount_rpm_cache "$LIVE_ROOT" "$DNF_CACHE_DIR"
    apply_mods
    # Downloads went straight into DNF_CACHE_DIR; release it before cleanup
    # and before mke2fs reads the rootfs.
    umount_rpm_cache "$LIVE_ROOT"
    unmount_live_root
    cleanup_live_image
}

#==========================
# Initrd self-heal (dracut)
#==========================
# The Fedora Live initrd is generated by dracut and must carry dmsquash-live.
# Unlike the old casper flow there is no stale prebuilt initrd: this runs from
# the FINAL rootfs on every `make` / `make iso`, and repairs an initrd that a
# manual desktop install may have rebuilt as host-only.
function rebuild_dracut_initrd_from_rootfs() {
    local stage="/root/dracut-rebuild"
    local host_stage="$LIVE_ROOT$stage"

    print_ok "Regenerating the Fedora Live dracut initrd from the final rootfs..."
    sudo mkdir -p "$host_stage"
    sudo cp "$SCRIPT_DIR/shared.sh" "$host_stage/shared.sh"
    sudo tee "$host_stage/rebuild.sh" > /dev/null <<'EOF'
#!/bin/bash
set -euo pipefail
# shellcheck disable=SC1091
source /root/dracut-rebuild/shared.sh

kernel_version=$(find /lib/modules -mindepth 1 -maxdepth 1 -type d \
    -printf '%f\n' 2>/dev/null | sort -V | tail -n 1 || true)
if [[ -z "$kernel_version" ]]; then
    print_error "No installed kernel modules found; cannot build the Live initrd"
    exit 1
fi

# dnf --installroot does not run kernel-install's %post, so /boot/vmlinuz-*
# is never created. lorax's findkernels only scans /boot for files named
# vmlinuz-<version>.<arch>; without one it fails with "No kernels found,
# cannot rebuild_initrds". Recreate it from the copy shipped inside
# /lib/modules/<kver>/vmlinuz, using the exact name lorax expects.
mkdir -p /boot
if [[ ! -e "/boot/vmlinuz-$kernel_version" ]]; then
    vmlinuz_src=""
    for candidate in \
        "/lib/modules/$kernel_version/vmlinuz" \
        "/usr/lib/modules/$kernel_version/vmlinuz" \
        "/lib/modules/$kernel_version/kernel/vmlinuz"; do
        if [[ -f "$candidate" ]]; then
            vmlinuz_src="$candidate"
            break
        fi
    done
    if [[ -n "$vmlinuz_src" ]]; then
        cp -f "$vmlinuz_src" "/boot/vmlinuz-$kernel_version"
        print_ok "Created /boot/vmlinuz-$kernel_version from $vmlinuz_src"
    else
        print_error "No vmlinuz found for $kernel_version; lorax findkernels will fail"
        print_info "vmlinuz files present in rootfs:"
        find / -xdev -name 'vmlinuz*' -print 2>/dev/null | head -20 || true
        exit 1
    fi
fi

# lorax 45.x only creates the EFI/BOOT directory (which its xorrisofs command
# grafts into the ISO unconditionally) when it finds gcd*.efi in the rootfs:
#   x86.tmpl:     %if exists("boot/efi/EFI/*/gcdx64.efi"): include efi.tmpl
#   aarch64.tmpl: includes efi.tmpl directly for UEFI-only media
#   efi.tmpl: install boot/efi/EFI/*/gcd<arch>.efi EFI/BOOT/grub<arch>.efi
# Fedora 45 ships that signed loader in the separate grub2-efi-*-cdboot
# subpackage, which installs it into /boot/efi/EFI/fedora directly. dnf
# --installroot runs no scriptlets and does not pull in that optional subpackage
# automatically, so self-heal from the packaged copy if it is missing. Do NOT
# rebuild it with grub2-mkimage here: the official file is pesign-signed and
# embeds the full GRUB module set and SBAT metadata.
ensure_live_gcd_efi() {
    local gcd_name
    local arch="${TARGET_ARCH:-$(uname -m)}"
    case "$arch" in
        x86_64) gcd_name=gcdx64.efi ;;
        aarch64) gcd_name=gcdaa64.efi ;;
        *)
            print_warn "Unsupported EFI architecture $arch; skipping gcd check"
            return 0
            ;;
    esac

    local existing
    existing=$(find /boot/efi/EFI -name "$gcd_name" -type f -print -quit 2>/dev/null || true)
    if [[ -n "$existing" ]]; then
        print_ok "Signed $gcd_name already present: $existing"
        return 0
    fi

    local packaged
    packaged=$(find /usr/lib/efi/grub2 -name "$gcd_name" -type f -print -quit 2>/dev/null || true)
    if [[ -n "$packaged" ]]; then
        local esp_dir=/boot/efi/EFI/fedora
        mkdir -p "$esp_dir"
        cp -f "$packaged" "$esp_dir/$gcd_name"
        print_ok "Restored signed $gcd_name from $packaged"
        return 0
    fi

    print_error "$gcd_name not found; install grub2-efi-*-cdboot in mod 01 / minimal.ks"
    return 1
}
ensure_live_gcd_efi

mkdir -p /etc/dracut.conf.d
cat > /etc/dracut.conf.d/99-fedora-live.conf <<'CONF'
hostonly="no"
add_dracutmodules+=" dmsquash-live "
CONF

# hostonly="no" normally includes every available kernel driver, but do not
# rely on that default alone: pin the virtual-machine storage/network drivers
# explicitly so Hyper-V Gen 2 (virtual DVD on synthetic SCSI), VMware,
# QEMU/KVM and Xen stay bootable even if dracut's defaults or omit_drivers
# change. hv_vmbus comes first because the other hv_* modules depend on it.
# Only modules present under /lib/modules/$kernel_version are added, so this
# is safe on aarch64 as well.
vm_drivers="hv_vmbus hv_storvsc hv_netvsc \
    vmw_pvscsi vmxnet3 mptspi mptsas \
    virtio_blk virtio_scsi virtio_pci virtio_net \
    nvme xen_blkfront xen_netfront sd_mod sr_mod cdrom"
added_drivers=""
for drv in $vm_drivers; do
    if find "/lib/modules/$kernel_version" -type f -name "${drv}.ko*" \
        -print -quit 2>/dev/null | grep -q .; then
        added_drivers="$added_drivers $drv"
    fi
done
if [[ -n "$added_drivers" ]]; then
    printf 'add_drivers+="%s "\n' "$added_drivers" \
        >> /etc/dracut.conf.d/99-fedora-live.conf
    print_ok "Pinned virtual-machine drivers: $added_drivers"
fi

initrd="/boot/initramfs-$kernel_version.img"
print_ok "Running dracut for kernel $kernel_version..."
dracut -f --kver "$kernel_version" "$initrd"
if [[ ! -f "$initrd" ]]; then
    print_error "dracut did not create $initrd"
    exit 1
fi

# Diagnostics: show what dracut has installed and what lsinitrd reports.
available_modules=$(dracut --list-modules 2>/dev/null || true)
print_info "Available dracut modules matching dmsquash-live:"
printf '%s\n' "$available_modules" | grep -i 'dmsquash-live' || true
print_info "lsinitrd -m modules matching dmsquash-live:"
lsinitrd -m "$initrd" 2>&1 | grep -i 'dmsquash-live' || true

# -m lists dracut modules; the plain listing is kept as an older-version fallback.
# `set -o pipefail` is active here: grep -q exits early and can give lsinitrd a
# SIGPIPE, making the whole pipeline fail even though the module was found.
# Capture the listing first, and use grep without -q so all input is consumed.
has_live_module() {
    local listed
    listed=$(lsinitrd -m "$initrd" 2>&1 || true)
    if printf '%s\n' "$listed" | grep -i 'dmsquash-live' >/dev/null; then
        return 0
    fi
    listed=$(lsinitrd "$initrd" 2>&1 || true)
    printf '%s\n' "$listed" | grep -i 'dmsquash-live' >/dev/null
}

# Repair rather than merely report: if dmsquash-live is absent, force-add it.
if ! has_live_module; then
    print_warn "dmsquash-live not confirmed in initrd; retrying with an explicit --add"
    dracut -f --add dmsquash-live --kver "$kernel_version" "$initrd"
fi

if ! has_live_module; then
    # lorax regenerates the Live initrd for the final ISO anyway. If dracut
    # reports the module as installed but lsinitrd cannot confirm it, do not
    # block the build; just leave a visible warning in the log.
    if printf '%s\n' "$available_modules" | grep -qi 'dmsquash-live'; then
        print_warn "lsinitrd could not confirm dmsquash-live in $initrd; module is installed and lorax will regenerate the Live initrd, continuing"
    else
        print_error "dracut module dmsquash-live is not installed; refusing to build the ISO"
        exit 1
    fi
fi

# Print the hypervisor/storage drivers that actually landed in the final
# initrd so a VM boot failure can be diagnosed from the build log. Capture the
# listing first: grep -q under pipefail can SIGPIPE lsinitrd and fail the step.
print_info "Hypervisor and storage drivers in $initrd:"
initrd_contents=$(lsinitrd "$initrd" 2>&1 || true)
printf '%s\n' "$initrd_contents" | grep -E \
    'hv_vmbus|hv_storvsc|hv_netvsc|vmw_pvscsi|virtio_blk|xen_blkfront|nvme|sd_mod|sr_mod' \
    || print_warn "No expected hypervisor/storage drivers confirmed in $initrd"

print_ok "Live initrd check finished for $kernel_version"
EOF
    sudo chmod +x "$host_stage/rebuild.sh"

    if ! sudo chroot "$LIVE_ROOT" /usr/bin/env \
        TARGET_ARCH="$TARGET_ARCH" \
        /bin/bash "$stage/rebuild.sh"; then
        sudo rm -rf "$host_stage" 2>/dev/null || true
        print_error "Failed to rebuild the Live initrd from the final rootfs"
        return 1
    fi
    sudo rm -rf "$host_stage" 2>/dev/null || true
    judge "Rebuild Live dracut initrd from final rootfs"
}

#==========================
# Payload + ISO assembly
#==========================
function pack_rootfs_to_fsimage() {
    local img="$FSIMG"
    local size_kb img_kb

    if [[ ! -d "$LIVE_ROOT/etc" ]]; then
        print_error "No built rootfs at $LIVE_ROOT"
        return 1
    fi

    size_kb=$(sudo du -sx --block-size=1K "$LIVE_ROOT" 2>/dev/null | awk '{print $1}')
    # 25% slack plus 512 MiB so packages added in a manual chroot still fit.
    img_kb=$(( size_kb + size_kb / 4 + 524288 ))
    print_ok "Packing rootfs into ext4 filesystem image (~$((img_kb / 1024)) MiB)..."
    sudo mkdir -p "$(dirname "$img")"
    sudo rm -f "$img"
    sudo truncate -s "${img_kb}K" "$img"
    sudo mkfs.ext4 -q -F -L live-rootfs -d "$LIVE_ROOT" "$img"
    judge "Pack rootfs into filesystem image"
}

function squashfs_args_if_supported() {
    # lorax controls squashfs compression with --compression (+ optional
    # --compress-arg), NOT --squashfs_args. Its own default is already xz,
    # but pass it explicitly so SQUASHFS_COMPRESSION always takes effect and
    # the log no longer claims we are silently using a default.
    SQUASHFS_ARGS=()
    if ! command -v livemedia-creator >/dev/null 2>&1; then
        return 0
    fi
    if ! livemedia-creator --help 2>&1 | grep -q -- '--compression'; then
        print_warn "This lorax has no --compression option; using its default (xz)."
        return 0
    fi
    case "${SQUASHFS_COMPRESSION:-xz}" in
        zstd)  SQUASHFS_ARGS=(--compression zstd --compress-arg "-Xcompression-level 19") ;;
        gzip)  SQUASHFS_ARGS=(--compression gzip --compress-arg "-Xcompression-level 9") ;;
        lzo)   SQUASHFS_ARGS=(--compression lzo) ;;
        lz4)   SQUASHFS_ARGS=(--compression lz4) ;;
        xz|*)  SQUASHFS_ARGS=(--compression xz --compress-arg "-Xdict-size 100%") ;;
    esac
    print_ok "SquashFS compression: ${SQUASHFS_COMPRESSION:-xz}"
}

# Lorax's grub2 templates hard-code `set default="1"` and put `rd.live.check`
# on that entry. On hybrid ISO/GPT images (especially when attached as a disk
# in VirtualBox) dracut can check a partition instead of the whole image and
# report a false checkisomd5 FAIL. Copy the installed templates, select the
# normal boot entry, and strip `rd.live.check` from every grub entry so no
# boot path triggers the media check.
LORAX_TEMPLATE_DIR="$SCRIPT_DIR/lorax-templates"
function prepare_lorax_templates() {
    local system_templates cfg
    local -a candidates=(/usr/share/lorax/templates.d/*)
    local patched=0 stripped=0

    if (( ${#candidates[@]} > 0 )) && [[ -d "${candidates[0]}" ]]; then
        system_templates="${candidates[0]}"
    else
        system_templates="/usr/share/lorax"
    fi
    [[ -d "$system_templates" ]] || {
        print_error "Lorax templates not found; cannot customize the boot menu"
        return 1
    }

    print_ok "Preparing lorax templates with the normal boot entry as default..."
    rm -rf "$LORAX_TEMPLATE_DIR"
    mkdir -p "$LORAX_TEMPLATE_DIR"
    cp -R "$system_templates/." "$LORAX_TEMPLATE_DIR/"

    # rd.live.check appears in several boot configs (grub2-*.cfg,
    # isolinux.cfg, possibly other templates), so scan every text file in the
    # copied template tree, not just the GRUB configs.
    while IFS= read -r -d '' cfg; do
        if [[ "$cfg" == */grub2-*.cfg ]] && grep -q '^set default="1"' "$cfg"; then
            sed -i 's/^set default="1"$/set default="0"/' "$cfg"
            patched=$((patched + 1))
        fi
        if grep -Iq 'rd.live.check' "$cfg"; then
            sed -i 's/[[:space:]]*rd\.live\.check//g' "$cfg"
            stripped=$((stripped + 1))
        fi
        # Show the boot process instead of hiding it behind `quiet`/`rhgb`,
        # and rename the old media-test entry now that it no longer tests.
        if [[ "$cfg" == */grub2-*.cfg || "$cfg" == */isolinux.cfg ]]; then
            sed -i -E 's/[[:space:]]+(quiet|rhgb)\b//g' "$cfg"
            # No auditd in the minimal payload: the kernel prints audit
            # successes to the console instead. Disable audit logging and
            # keep only warnings/errors from printk; systemd status still shows.
            sed -i -E '/^[[:space:]]*(linux|append)[[:space:]]/ s/$/ audit=0 loglevel=4/' "$cfg"
            sed -i "s/menuentry 'Test this media & \(.*\)'/menuentry '\1 (no media check)'/" "$cfg"
        fi
    done < <(find "$LORAX_TEMPLATE_DIR" -type f -print0 2>/dev/null)
    (( patched > 0 )) || print_warn "No grub2 default entry was patched"
    (( stripped > 0 )) || print_warn "No rd.live.check argument was stripped from lorax templates"
    if grep -I -Rqs 'rd.live.check' "$LORAX_TEMPLATE_DIR"; then
        print_error "rd.live.check is still present in the generated lorax templates"
        return 1
    fi
    judge "Prepare lorax templates"
}

function build_iso() {
    local iso_name="$TARGET_BUSINESS_NAME-$TARGET_BUILD_VERSION-$BUILD_DATE-$TARGET_ARCH.iso"
    local produced=""

    print_ok "Building Fedora Live ISO with livemedia-creator..."
    prepare_lorax_templates
    squashfs_args_if_supported

    # --resultdir must NOT exist before lmc runs; lmc creates it. Remove any
    # leftovers from an earlier run (e.g. a CI cache restore) first.
    sudo rm -rf "$LMC_RESULT"
    sudo mkdir -p "$SCRIPT_DIR/dist"
    sudo livemedia-creator \
        --make-iso \
        --fs-image "$FSIMG" \
        --ks "$KICKSTART_FILE" \
        --project "$TARGET_BUSINESS_NAME" \
        --releasever "$TARGET_FEDORA_VERSION" \
        --volid "$LIVE_MEDIA_LABEL" \
        --resultdir "$LMC_RESULT" \
        --lorax-templates "$LORAX_TEMPLATE_DIR" \
        --iso-only \
        --iso-name "$iso_name" \
        "${SQUASHFS_ARGS[@]}"
    judge "Build ISO with livemedia-creator"

    produced=$(find "$LMC_RESULT" -type f -name "$iso_name" -print -quit 2>/dev/null || true)
    if [[ -z "$produced" ]]; then
        produced=$(find "$LMC_RESULT" -type f -name '*.iso' -print -quit 2>/dev/null || true)
    fi
    if [[ -z "$produced" ]]; then
        print_error "livemedia-creator produced no ISO in $LMC_RESULT"
        return 1
    fi

    sudo mv "$produced" "$SCRIPT_DIR/dist/$iso_name"
    judge "Move ISO into dist/"

    if command -v implantisomd5 >/dev/null 2>&1; then
        print_ok "Embedding the Fedora Live media checksum..."
        sudo implantisomd5 --force "$SCRIPT_DIR/dist/$iso_name"
        judge "Embed ISO media checksum"
    fi

    print_ok "Generating sha256 checksum..."
    local hash
    hash=$(sha256sum "$SCRIPT_DIR/dist/$iso_name" | cut -d ' ' -f 1)
    echo "$hash  $iso_name" > "$SCRIPT_DIR/dist/$iso_name.sha256"
    judge "Generate sha256 checksum"

    print_ok "ISO ready: $SCRIPT_DIR/dist/$iso_name"
}

#==========================
# Re-apply the Live SSH option
#==========================
# `make iso` only repacks the rootfs and does NOT run apply_mods(), so changing
# ENABLE_SSH in `make cfg` / `make menuconfig` and then running `make iso` used
# to leave openssh-server uninstalled. Re-run mods/04-ssh-mod against the
# current args.sh right before packing so `make` and `make iso` both honor the
# SSH option: install openssh-server, enable sshd at boot, set root/root and
# allow root password login. The mod is idempotent in both directions (0
# disables sshd again), so re-running it on every pack is safe.
function apply_ssh_option_from_args() {
    local root="$LIVE_ROOT"
    local ssh_value="${ENABLE_SSH:-0}"

    print_ok "Applying Live SSH option (ENABLE_SSH=$ssh_value)..."

    # Refresh the mod scripts inside the rootfs: it may be from an older build
    # or a Cubic/customized rootfs where /root/mods is stale or missing.
    sudo mkdir -p "$root/root/mods"
    sudo cp -r "$SCRIPT_DIR/mods/." "$root/root/mods/"
    sudo cp "$SCRIPT_DIR/args.sh" "$root/root/mods/args.sh"
    sudo cp "$SCRIPT_DIR/shared.sh" "$root/root/mods/shared.sh"

    # Turning SSH on for an existing rootfs runs `dnf install openssh-server`
    # inside the chroot, which needs a resolver. cleanup_live_image() removes
    # /etc/resolv.conf after every build, so restore it when missing.
    if [[ ! -s "$root/etc/resolv.conf" ]] || \
       ! grep -Eq '^[[:space:]]*nameserver' "$root/etc/resolv.conf" 2>/dev/null; then
        sudo cp -L /etc/resolv.conf "$root/etc/resolv.conf" 2>/dev/null || true
    fi

    sudo chroot "$root" /usr/bin/env \
        ENABLE_SSH="$ssh_value" \
        TARGET_ARCH="$TARGET_ARCH" \
        TARGET_FEDORA_VERSION="$TARGET_FEDORA_VERSION" \
        TARGET_NAME="$TARGET_NAME" \
        TARGET_BUSINESS_NAME="$TARGET_BUSINESS_NAME" \
        TARGET_BUILD_VERSION="$TARGET_BUILD_VERSION" \
        bash -c 'source /root/mods/shared.sh; source /root/mods/args.sh; bash /root/mods/04-ssh-mod/install.sh'
    judge "Apply Live SSH option (ENABLE_SSH=$ssh_value)"
}

#==========================
# Shared finalize path
#==========================
# Both `make` and `make iso` go through here. The initrd is regenerated from
# the final rootfs BEFORE packing, so a manual change can never be shipped
# with a stale or host-only dracut image.
function finalize_and_build_iso() {
    mount_chroot_fs
    mount_rpm_cache "$LIVE_ROOT" "$DNF_CACHE_DIR"
    apply_ssh_option_from_args
    if ! rebuild_dracut_initrd_from_rootfs; then
        unmount_live_root
        return 1
    fi
    unmount_live_root

    # Trim AFTER the rebuild, so no builder state is packed into the image.
    cleanup_live_image
    pack_rootfs_to_fsimage
    build_iso
}

#==========================
# Cleanup helpers / prompts
#==========================
function umount_on_exit() {
    sleep 2
    print_ok "Unmounting filesystems before exit..."
    local mp rc=0
    umount_rpm_cache "$LIVE_ROOT"
    for mp in dev/pts sys proc dev run; do
        local target="$LIVE_ROOT/$mp"
        mountpoint -q "$target" 2>/dev/null || continue
        if sudo umount "$target" 2>/dev/null || sudo umount -lf "$target"; then
            continue
        fi
        print_warn "Could not unmount $target (still busy)"
        rc=1
    done
    if [[ $rc -eq 0 ]]; then
        print_ok "Unmount filesystems before exit succeeded"
    else
        print_error "Unmount filesystems before exit failed"
    fi
    return 0
}

function find_stale_mounts() {
    local sub
    for sub in var/cache/dnf dev/pts sys proc dev run; do
        if [[ -e "$LIVE_ROOT/$sub" ]] && mountpoint -q "$LIVE_ROOT/$sub" 2>/dev/null; then
            printf '%s\n' "$LIVE_ROOT/$sub"
        fi
    done
}

function prompt_startup_cleanup() {
    local mounts message reply
    mounts=$(find_stale_mounts)
    if [[ -n "$mounts" ]]; then
        message="$DIALOG_KEYS_HINT\n\nStale build mounts detected:\n\n$mounts\n\nContinue with the build anyway?"
    else
        message="$DIALOG_KEYS_HINT\n\nNo stale build mounts were found. Continue with the build?"
    fi

    if [[ -t 0 && -z "${CI:-}" ]] && command -v whiptail >/dev/null 2>&1; then
        if ! whiptail --title "Build cleanup" --yesno "$message" 18 76; then
            print_error "Cancelled by user."
            exit 1
        fi
    elif [[ -t 0 && -z "${CI:-}" ]]; then
        printf '%b\n' "$message"
        read -r -p "Continue? [Y/n] " reply
        if [[ "$reply" =~ ^[Nn] ]]; then
            print_error "Cancelled by user."
            exit 1
        fi
    else
        print_ok "Non-interactive build: continuing with the build."
    fi
}

function check_live_root() {
    if [[ ! -d "$LIVE_ROOT" || ! -d "$LIVE_ROOT/etc" ]]; then
        if [[ "${1:-}" != "-q" ]]; then
            print_error "Built Live root not found at $LIVE_ROOT"
            echo "Run 'make' once to build the system before using this target." >&2
        fi
        return 1
    fi
}

function unmount_live_root() {
    local mp target
    umount_rpm_cache "$LIVE_ROOT"
    for mp in dev/pts sys proc dev run; do
        target="$LIVE_ROOT/$mp"
        mountpoint -q "$target" 2>/dev/null || continue
        sudo umount "$target" 2>/dev/null || sudo umount -lf "$target" 2>/dev/null || true
    done
}

#==========================
# Modes
#==========================
function build_from_scratch() {
    prompt_startup_cleanup
    bind_signal
    prepare_iso_directory
    build_rootfs
    finalize_and_build_iso
    echo "$0 - Build completed: $SCRIPT_DIR/dist"
}

function enter_chroot_mode() {
    if ! check_live_root -q; then
        print_warn "No built root found; building the rootfs first (no ISO will be produced)..."
        prompt_startup_cleanup
        bind_signal
        prepare_iso_directory
        build_rootfs
        check_live_root || exit 1
    fi
    unmount_live_root

    mount_chroot_fs
    mount_rpm_cache "$LIVE_ROOT" "$DNF_CACHE_DIR"
    trap unmount_live_root EXIT

    local shell=/bin/bash shell_args=(--login)
    if [[ ! -x "$LIVE_ROOT/bin/bash" ]]; then
        shell=/bin/sh
        shell_args=()
    fi

    echo
    print_ok "Entering the Fedora rootfs chroot. Type 'exit' or press Ctrl-D to return."
    print_warn "Changes stay in $LIVE_ROOT. Nothing is packed here; run 'make iso' afterwards."
    sudo chroot "$LIVE_ROOT" "$shell" "${shell_args[@]}" || true

    print_ok "Chroot session finished; filesystems are being unmounted."
    # No initrd rebuild and no squashfs/ISO here on purpose: `make iso` is the
    # single packing point and regenerates dracut from the final rootfs.
}

function regenerate_iso_mode() {
    check_live_root || exit 1
    if [[ ! -d "$SCRIPT_DIR/fsimg" ]]; then
        print_error "Previous build output (fsimg/) not found"
        echo "Run 'make' once before 'make iso'." >&2
        exit 1
    fi
    unmount_live_root
    bind_signal
    finalize_and_build_iso
    print_ok "ISO rebuilt from the customized Live root."
}

# Business call tree (execution order):
# main
# ├── build_from_scratch (default `make`)
# │   ├── prompt_startup_cleanup
# │   ├── bind_signal -> umount_on_exit (EXIT trap)
# │   ├── prepare_iso_directory
# │   ├── build_rootfs
# │   │   ├── bootstrap_rootfs -> dnf --installroot -> new_building_os/
# │   │   ├── mount_chroot_fs + mount_rpm_cache
# │   │   ├── apply_mods -> /root/mods/install_all_mods.sh (inside chroot)
# │   │   └── umount + cleanup_live_image
# │   └── finalize_and_build_iso
# │       ├── rebuild_dracut_initrd_from_rootfs (recreates /boot/vmlinuz,
# │       │   restores signed gcd*.efi for lorax EFI/BOOT, self-heals dmsquash-live)
# │       ├── pack_rootfs_to_fsimage -> fsimg/rootfs.img (ext4)
# │       └── build_iso -> livemedia-creator --make-iso --fs-image -> dist/*.iso
# ├── --chroot -> build rootfs only when missing -> mount -> interactive shell
# │              -> unmount on exit (NO packing, NO ISO)
# └── --iso    -> finalize_and_build_iso -> dist/*.iso (the only packing path)
# =============   main  ================
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    cd "$SCRIPT_DIR"
    case "${1:-}" in
        --chroot)
            enter_chroot_mode
            ;;
        --iso)
            regenerate_iso_mode
            ;;
        "")
            build_from_scratch
            ;;
        *)
            print_error "Unknown option: $1"
            echo "Usage: $0 [--chroot|--iso]" >&2
            exit 1
            ;;
    esac
fi
