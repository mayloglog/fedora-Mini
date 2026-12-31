# Makefile — Fedora Live base build orchestrator (lorax / kickstart)
SHELL         := /usr/bin/env bash
.DEFAULT_GOAL := current

# Fedora host packages. lorax brings livemedia-creator, dracut, grub2 and the
# signed shim/grub payloads, so no separate signed-bootloader workshop is
# needed (unlike the Ubuntu casper flow this project was derived from).
DEPS := \
  dnf \
  make \
  sudo \
  util-linux \
  lorax \
  dracut \
  squashfs-tools \
  xorriso \
  mtools \
  dosfstools \
  e2fsprogs \
  isomd5sum \
  rpm \
  gnupg2 \
  curl \
  wget2-wget \
  whiptail

# Cross-architecture chroot execution (e.g. x86_64 host -> aarch64 target)
# needs qemu-user-static and binfmt_misc registration. Native builds keep
# DEPS_CROSS empty so their dependency list is unchanged.
HOST_ARCH ?= $(shell uname -m)
TARGET_ARCH ?= $(shell env -u TARGET_ARCH bash -c 'source ./args.sh; printf "%s\n" "$$TARGET_ARCH"')
DEPS_CROSS :=
ifneq ($(HOST_ARCH),$(TARGET_ARCH))
DEPS_CROSS += qemu-user-static
endif
DEPS := $(DEPS) $(DEPS_CROSS)
TARGET_FEDORA_VERSION ?= $(shell bash -c 'source ./args.sh; printf "%s\n" "$$TARGET_FEDORA_VERSION"')

.PHONY: current clean bootstrap menuconfig customize cfg fix-perms chroot iso help

fix-perms:
	@echo "[MAKE] Restoring executable permissions and Unix line endings..."
	@sed -i 's/\r$$//' ./*.sh mods/*.sh mods/*/install.sh \
		calamares/install.sh calamares/scripts/calamares-before calamares/scripts/calamares-final 2>/dev/null || true
	@chmod +x ./*.sh mods/*.sh mods/*/install.sh \
		calamares/install.sh calamares/scripts/calamares-before calamares/scripts/calamares-final 2>/dev/null || true

help:
	@echo "Usage:"
	@echo "  make          (or make current)   Build current Fedora base + ISO"
	@echo "  make customize (or make cfg)      Set arch, name, version, release, channel and repo (TUI)"
	@echo "  make fix-perms                    Restore executable bits and Unix line endings"
	@echo "  make menuconfig                   Configure build options (TUI)"
	@echo "  make clean                        Remove build artifacts (keeps RPM cache)"
	@echo "  make bootstrap                    Validate environment and deps"
	@echo "  make chroot                       Enter Live chroot (build rootfs first if missing); no ISO"
	@echo "  make iso                          Repack rootfs into squashfs + ISO after customization"

bootstrap: fix-perms
	@if [ "$$(id -u)" -eq 0 ]; then \
	  echo "Error: Do not run as root"; \
	  exit 1; \
	fi
	@os_id=""; \
	if [ -r /etc/os-release ]; then \
	  os_id="$$( . /etc/os-release; printf '%s' "$${ID:-}" )"; \
	fi; \
	case "$$os_id" in \
	  fedora) ;; \
	  *) \
	    message="Unsupported OS: $${os_id:-unknown}\n\nThis builder uses dnf, lorax and livemedia-creator. Supported:\n  Fedora (and nothing else).\n\nDetected ID: $${os_id:-unknown}\n\nRun this on a Fedora host."; \
	    if command -v whiptail >/dev/null 2>&1; then \
	      . ./shared.sh; \
	      whiptail --title "Unsupported OS" --msgbox "$$message" 12 72 2>/dev/null || true; \
	    fi; \
	    printf '%b\n' "$$message" >&2; \
	    exit 1 ;; \
	esac
	@host_release="$$( . /etc/os-release; printf '%s' "$${VERSION_ID:-unknown}" )"; \
	target="$(TARGET_FEDORA_VERSION)"; \
	allow_cross=$$(grep -E '^[[:space:]]*export[[:space:]]+ALLOW_CROSS_VERSION_BUILD=' args.sh | sed -E 's/^[^=]*=//; s/^["'"'"']//; s/["'"'"'][[:space:]]*$$//' | head -1 || true); \
	if [ "$$host_release" != "$$target" ]; then \
	  if [ "$$allow_cross" = "1" ]; then \
	    echo "[MAKE] Warning: host Fedora $$host_release != target $$target; cross-version build allowed."; \
	  else \
	    echo "Error: Host Fedora $$host_release != target $$target"; \
	    echo "Set ALLOW_CROSS_VERSION_BUILD=1 in args.sh to build a different Fedora release."; \
	    exit 1; \
	  fi; \
	fi
	@missing="" ; \
	for pkg in $(DEPS); do \
	  if ! rpm -q $$pkg >/dev/null 2>&1; then \
	    missing="$$missing $$pkg"; \
	  fi; \
	done; \
	if [ -n "$$missing" ]; then \
	  echo "Missing packages:$$missing"; \
	  echo "Installing missing dependencies..."; \
	  sudo dnf install -y $$missing; \
	else \
	  echo "[MAKE] All required packages are already installed."; \
	fi
	@if [ "$(HOST_ARCH)" != "$(TARGET_ARCH)" ]; then \
	  echo "[MAKE] Cross-architecture build ($(HOST_ARCH) -> $(TARGET_ARCH)): registering qemu binfmt handlers..."; \
	  sudo systemctl enable --now systemd-binfmt 2>/dev/null || \
	    echo "[MAKE] Warning: could not start systemd-binfmt; ensure qemu-$(TARGET_ARCH)-static is registered in /proc/sys/fs/binfmt_misc."; \
	fi

menuconfig: fix-perms
	@bash ./menuconfig.sh

customize: fix-perms
	@bash ./customize.sh

# Short alias for customize
cfg: customize

current: bootstrap
	@echo "[MAKE] Building minimal Fedora base..."
	@bash ./build.sh

chroot: fix-perms
	@bash ./build.sh --chroot

iso: fix-perms
	@bash ./build.sh --iso

clean: fix-perms
	@echo "[MAKE] Cleaning build artifacts..."
	@bash ./clean_all.sh
	@echo "[MAKE] Clean complete."
