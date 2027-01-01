# Fedora Mini — minimal Fedora Live base builder

> Language / 语言: English | [中文](docs/README.zh-CN.md)

Fedora Mini aims to let ordinary users produce a small Fedora Live ISO with as few commands as possible. It provides a clean starting point for customization with the Fedora-enabled [Cubic-fedora](https://github.com/mayloglog/cubic_fedora) fork or directly in chroot, and is especially useful for users who want to build their own Linux and generate an installable ISO for batch deployment. It is derived from AnduinOS-2 and rebuilt on Fedora's native toolchain.

If you prefer to customize Ubuntu or an Arch/Manjaro system, see my other two projects [Ubuntu-Mini](https://github.com/mayloglog/Ubuntu-Mini) or [arch-mini](https://github.com/mayloglog/arch-mini).

## Requirements

- A Fedora host (other distributions are refused).
- Run as a normal user with sudo; do not run as root directly.
- Network access to the Fedora mirrors (or a configured custom repository).
- Host tools are installed automatically by make bootstrap if missing.

## Quick start

```
make bootstrap     # check the host and install dependencies
make               # full build: rootfs + ISO in dist/
```

Optional configuration before building:

```
make cfg           # (alias of make customize) set name, version, Fedora release, channel, custom repo, Live SSH (TUI)
make menuconfig    # edit args.sh in detail (TUI)
```

To customize interactively before packing:

```
make chroot        # build the rootfs if needed, then enter it
# install a desktop, adjust configuration, then type exit
make iso           # repack the customized rootfs into dist/*.iso
```

The recommended workflow is: `make cfg` to set system parameters → `make chroot` to build the minimal base and enter the chroot environment → install your own desktop environment and packages in the chroot, configure your own system settings and working environment → exit the `chroot`, then use `make iso` to pack it into an ISO.

Running `make` directly produces a complete minimal ISO in a single step.

Boot the ISO from dist/ to verify it, or open it with Cubic-fedora to continue customizing.

By default the ISO is **console-only**: live console accounts are `root` and `liveuser` with **empty passwords** — just press Enter at the `Password:` prompt. `root` is configured by `mods/03-live-account-mod` at build time; `liveuser` is created at boot by `create-live-user.service` (installed by the same mod), so it is in `wheel` with passwordless sudo and its /home directory is copied fresh from `/etc/skel` on every boot. Put dotfiles under `/etc/skel` to customize it.

To make the ISO reachable over SSH, choose **y** for Live SSH in `make cfg` / `make menuconfig` (or set `ENABLE_SSH=1`). `mods/04-ssh-mod` then installs `openssh-server`, enables `sshd.service` at boot, sets the `root` password to **`root`**, and allows root password login (`PermitRootLogin yes`). This default credential is for debugging only — change or lock it before installing to disk or exposing the VM to an untrusted network. With `ENABLE_SSH=0` (default), `openssh-server` is not installed, sshd is disabled, and `root` stays empty-password. Manual GitHub Actions builds expose the same `enable_ssh` toggle.

Toggling that option is picked up by `make iso` alone: before packing, `apply_ssh_option_from_args()` in `build.sh` re-applies `mods/04-ssh-mod` from the current `args.sh` (installs `openssh-server`, enables sshd, sets root/root, opens firewalld when present), so a full `make` is not required. After a Calamares disk install the target keeps sshd (when SSH was enabled at build time), but `calamares-final` locks root and switches `PermitRootLogin` to `prohibit-password` — log in as the regular user created during installation.

## Caching and cleanup

- All RPM packages downloaded during the build are kept in the dnf-cache directory and reused on every build, avoiding re-downloads when the network is unstable or a build fails, and making repeated build testing convenient.

- RPMs downloaded in chroot go straight into a persistent cache via bind mount and are unmounted before packing, so host cache files never enter the squashfs. This avoids re-downloading RPM packages when the network is unstable.

- make clean removes new_building_os/, image/, fsimg/ and dist/, but preserves downloaded RPMs in the cache first.

- Startup stale-mount detection warns about leftover mounts from interrupted builds.

## Configuration

All settings live in args.sh, which make customize and make menuconfig edit through a terminal UI. The most useful options are:

- TARGET_FEDORA_VERSION — Fedora release to build, or rawhide (default 45).
- FEDORA_CHANNEL — repository channel: `stable` (default), `testing` (adds updates-testing), or `rawhide` (rolling development tree; forces the release to rawhide). Selected in `make cfg`; build.sh writes the matching .repo files so it changes what dnf actually installs.
- TARGET_NAME / TARGET_BUSINESS_NAME — system name and display name.
- TARGET_ARCH — x86_64 or aarch64. Selected in `make cfg` (default: host architecture); aarch64 produces a UEFI-only ISO and uses minimal-aarch64.ks.
- SQUASHFS_COMPRESSION — xz (default), zstd, gzip, lzo or lz4.
- KEEP_DOWNLOADED_RPMS — reuse downloaded packages between builds (default 1).
- ENABLE_SSH — `0` (default) console-only, root empty password; `1` installs openssh-server, enables sshd at boot and sets root password to `root`. Selected in `make cfg` / `make menuconfig`.

Most settings can also be provided as environment variables, which is how CI builds Fedora 45 without editing args.sh.

## What the ISO contains

- Fedora base packages only (fedora-release, kernel-core, dracut + dracut-config-generic + dracut-live, NetworkManager, core CLI tools, GRUB/UEFI bootloaders matched to TARGET_ARCH: x86_64 uses grub2-pc, grub2-efi-x64, shim-x64; aarch64 uses grub2-efi-aa64, shim-aa64 with no BIOS loader).
- No desktop environment, no branding, no language packs beyond en_US.
- A generic, hardware-agnostic dracut initrd with the Live root filesystem modules enabled.
- Standard Fedora Live layout produced by lorax (LiveOS/squashfs.img, images/pxeboot/, EFI + BIOS bootloaders on x86_64, EFI only on aarch64).
- Optional SSH server (`ENABLE_SSH=1`, off by default) with root/root login for debugging.

## Project structure

- makefile — build entry points: make, make chroot, make iso, make clean, make bootstrap.
- build.sh — rootfs creation, initrd regeneration, ISO packing and output.
- args.sh — build configuration.
- shared.sh — shared helper functions.
- customize.sh / menuconfig.sh — terminal UI for editing configuration.
- clean_all.sh — cleanup while keeping the RPM cache.
- minimal.ks / minimal-aarch64.ks — kickstart selected by TARGET_ARCH for the ISO builder.
- mods/ — numbered customization scripts run inside the rootfs, plus install_all_mods.sh.
- keys/ — place custom repository keys here.
- test/ — end-to-end test scripts: test/test-xfce-build.sh (chroot → XFCE → make iso) and test/test-cinnamon-build.sh (chroot → Cinnamon → make iso).
- docs/xfce-customization.md — pitfalls and notes for installing XFCE on the minimal rootfs.
- docs/cinnamon-customization.md — full Cinnamon desktop install flow and notes.
- docs/PITFALLS.zh-CN.md — Chinese handover guide: build/rootfs/boot/desktop/CI pitfalls and multi-machine workflow.
- docs/iso-cleanup.zh-CN.md — Chinese pre-packaging cleanup checklist for a smaller, cleaner Live ISO.
- calamares/ — optional Calamares GUI installer bundle for the Live ISO (unpacks ISO:/LiveOS/squashfs.img); see docs/calamares-installer.zh-CN.md.
- .github/workflows/build-iso.yml — manual (`workflow_dispatch`) ISO build on GitHub Actions, with an `enable_ssh` toggle.
- .github/workflows/test-xfce.yml — runs the XFCE test and uploads the test ISO as an artifact.
- .github/workflows/test-cinnamon.yml — runs the Cinnamon test and uploads the test ISO as an artifact.

## License

GPL-3.0. This project is derived from AnduinOS-2, which is licensed under GPL-3.0. Software packages installed into the generated ISO keep their own upstream licenses.
