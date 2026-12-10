# Fedora Mini — minimal Fedora Live base builder

Fedora Mini aims to produce a small Fedora Live ISO as a clean starting point for customization with the Fedora-enabled [Cubic-fedora](https://github.com/mayloglog/cubic_fedora) fork or directly in chroot. It is derived from AnduinOS-2 and rebuilt on Fedora's native toolchain.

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
make customize     # set name, version, Fedora release, custom repository (TUI)
make menuconfig    # edit args.sh in detail (TUI)
```

To customize interactively before packing:

```
make chroot        # build the rootfs if needed, then enter it
# install a desktop, adjust configuration, then type exit
make iso           # repack the customized rootfs into dist/*.iso
```

The recommended workflow is make chroot → customize your system freely → make iso. Running make once produces a complete minimal ISO in a single step. Boot the ISO from dist/ to verify it, or open it with Cubic-fedora to continue customizing.

Live console accounts are `root` and `fedora` with **empty passwords** — just press Enter at the `Password:` prompt (created by `mods/03-live-account-mod`). `fedora` is in `wheel` with passwordless sudo.

## Caching and cleanup

- RPMs downloaded in chroot go straight into a persistent cache via bind mount and are unmounted before packing, so host cache files never enter the squashfs. This avoids re-downloading RPM packages when the network is unstable.
- make clean removes new_building_os/, image/, fsimg/ and dist/, but preserves downloaded RPMs in the cache first.
- Startup stale-mount detection warns about leftover mounts from interrupted builds.

## Configuration

All settings live in args.sh, which make customize and make menuconfig edit through a terminal UI. The most useful options are:

- TARGET_FEDORA_VERSION — Fedora release to build, or rawhide (default 45).
- TARGET_NAME / TARGET_BUSINESS_NAME — system name and display name.
- TARGET_ARCH — x86_64 or aarch64.
- SQUASHFS_COMPRESSION — xz (default), zstd, gzip, lzo or lz4.
- KEEP_DOWNLOADED_RPMS — reuse downloaded packages between builds (default 1).

Most settings can also be provided as environment variables, which is how CI builds Fedora 45 without editing args.sh.

## What the ISO contains

- Fedora base packages only (fedora-release, kernel-core, dracut + dracut-config-generic + dracut-live, NetworkManager, core CLI tools, GRUB/UEFI bootloaders: grub2-pc, grub2-efi-x64, shim-x64).
- No desktop environment, no branding, no language packs beyond en_US.
- A generic, hardware-agnostic dracut initrd with the Live root filesystem modules enabled.
- Standard Fedora Live layout produced by lorax (LiveOS/squashfs.img, images/pxeboot/, EFI + BIOS bootloaders).

## Project structure

- makefile — build entry points: make, make chroot, make iso, make clean, make bootstrap.
- build.sh — rootfs creation, initrd regeneration, ISO packing and output.
- args.sh — build configuration.
- shared.sh — shared helper functions.
- customize.sh / menuconfig.sh — terminal UI for editing configuration.
- clean_all.sh — cleanup while keeping the RPM cache.
- minimal.ks — kickstart used by the ISO builder.
- mods/ — numbered customization scripts run inside the rootfs, plus install_all_mods.sh.
- keys/ — place custom repository keys here.
- test/ — end-to-end test scripts: test/test-xfce-build.sh (chroot → XFCE → make iso) and test/test-cinnamon-build.sh (chroot → Cinnamon → make iso).
- docs/xfce-customization.md — pitfalls and notes for installing XFCE on the minimal rootfs.
- docs/cinnamon-customization.md — full Cinnamon desktop install flow and notes.
- .github/workflows/build-iso.yml — automated ISO build on GitHub Actions.
- .github/workflows/test-xfce.yml — runs the XFCE test and uploads the test ISO as an artifact.
- .github/workflows/test-cinnamon.yml — runs the Cinnamon test and uploads the test ISO as an artifact.

## License

GPL-3.0. This project is derived from AnduinOS-2, which is licensed under GPL-3.0. Software packages installed into the generated ISO keep their own upstream licenses.

---

# Fedora Mini — 最小化 Fedora Live 底座构建器

Fedora Mini 的目标是产出一个小巧的 Fedora Live ISO，作为使用支持 Fedora 的 [Cubic-fedora](https://github.com/mayloglog/cubic_fedora) 分支定制或者直接在chroot中定制的干净起点。它派生自 AnduinOS-2，改用 Fedora 原生工具链构建。

## 要求

- Fedora 宿主机（其他发行版会被拒绝）。
- 以普通用户配合 sudo 运行，不要直接用 root。
- 能访问 Fedora 镜像（或配置好的自定义仓库）。
- 缺失的宿主工具会由 make bootstrap 自动安装。

## 快速开始

```
make bootstrap     # 检查宿主环境并安装依赖
make               # 完整构建：rootfs + ISO，输出到 dist/
```

构建前可选的配置步骤：

```
make customize     # 设置名称、版本、Fedora 版本、自定义仓库（TUI）
make menuconfig    # 细粒度编辑 args.sh（TUI）
```

也可以先进入 chroot 定制，再打包：

```
make chroot        # 若尚无 rootfs 则先构建，然后进入 chroot
# 安装桌面、调整配置，完成后输入 exit 退出
make iso           # 把定制后的 rootfs 重新打包为 dist/*.iso
```

推荐流程是 make chroot →自由定制你的系统→ make iso；直接执行 make 则可一步生成完整的最小化 ISO。从 dist/ 启动 ISO 验证，或用 Cubic-fedora 打开继续定制。

Live 控制台账号为 `root` 和 `fedora`，**密码为空**（在 `Password:` 提示直接回车即可），由 `mods/03-live-account-mod` 创建；`fedora` 在 wheel 组且 sudo 免密。

## 缓存与清理

- chroot 中下载的 RPM 通过 bind mount 直接进入持久化缓存，并在打包前卸载，确保宿主缓存文件不会进入 squashfs。目的是避免因网络波动而重复下载RPM包。
- make clean 会删除 new_building_os/、image/、fsimg/ 和 dist/，但会先保留下载的 RPM 到缓存中。
- 启动时的残留挂载检测会对中断构建遗留的挂载给出警告。

## 配置

所有设置都在 args.sh 中，make customize 和 make menuconfig 通过终端界面编辑它。常用选项：

- TARGET_FEDORA_VERSION — 要构建的 Fedora 版本，或 rawhide（默认 45）。
- TARGET_NAME / TARGET_BUSINESS_NAME — 系统名称与显示名称。
- TARGET_ARCH — x86_64 或 aarch64。
- SQUASHFS_COMPRESSION — xz（默认）、zstd、gzip、lzo 或 lz4。
- KEEP_DOWNLOADED_RPMS — 在多次构建间复用下载的包（默认 1）。

大多数设置也可以用环境变量提供，CI 正是通过这种方式在不修改 args.sh 的情况下构建 Fedora 45。

## ISO 内容

- 仅 Fedora 基础包（fedora-release、kernel-core、dracut + dracut-config-generic + dracut-live、NetworkManager、核心命令行工具、GRUB/UEFI 引导程序：grub2-pc、grub2-efi-x64、shim-x64）。
- 无桌面环境、无品牌元素、除 en_US 外无语言包。
- 通用、与硬件无关的 dracut initrd，启用 Live 根文件系统模块。
- 由 lorax 生成的标准 Fedora Live 布局（LiveOS/squashfs.img、images/pxeboot/、EFI + BIOS 引导程序）

## 代码介绍

- makefile — 构建入口：make、make chroot、make iso、make clean、make bootstrap。
- build.sh — 创建 rootfs、重建 initrd、打包 ISO 与输出。
- args.sh — 构建配置。
- shared.sh — 公共辅助函数。
- customize.sh / menuconfig.sh — 编辑配置的终端界面。
- clean_all.sh — 清理构建产物，但保留 RPM 缓存。
- minimal.ks — 生成 ISO 时使用的 kickstart。
- mods/ — 在 rootfs 内按顺序执行的定制脚本，以及 install_all_mods.sh。
- keys/ — 存放自定义仓库密钥。
- test/ — 端到端测试脚本：test/test-xfce-build.sh（chroot → XFCE → make iso）和 test/test-cinnamon-build.sh（chroot → 肉桂 → make iso）。
- docs/xfce-customization.md — 在最小 rootfs 上安装 XFCE 的踩坑与注意事项。
- docs/cinnamon-customization.md — 完整肉桂桌面的安装流程与注意事项。
- .github/workflows/build-iso.yml — GitHub Actions 自动构建。
- .github/workflows/test-xfce.yml — 执行 XFCE 测试并把测试 ISO 作为构建产物输出。
- .github/workflows/test-cinnamon.yml — 执行肉桂测试并把测试 ISO 作为构建产物输出。

## 许可证

GPL-3.0。本项目派生自采用 GPL-3.0 许可的 AnduinOS-2。安装进生成 ISO 的软件包保留各自上游的许可证。
