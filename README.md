# Fedora Mini — minimal Fedora Live base builder

A small, script-driven builder that produces a **minimal Fedora Live ISO** intended as a clean base for further customization (for example with a Fedora-enabled Cubic). It uses the Fedora-native toolchain: dnf --installroot for the root filesystem and lorax / livemedia-creator for the bootable ISO, with a dracut-generated Live initrd carrying dmsquash-live.

This project is derived from AnduinOS-2, reworked from the Ubuntu/casper stack to the Fedora/dracut/lorax stack.

For graphical post-processing of the generated ISO, use the Fedora-enabled Cubic fork: https://github.com/mayloglog/cubic_fedora

## What the ISO contains

- Fedora base packages only (fedora-release, kernel-core, dracut + dracut-config-generic + dracut-live, NetworkManager, core CLI tools, GRUB/UEFI bootloaders: grub2-pc, grub2-efi-x64, shim-x64).
- No desktop environment, no branding, no language packs beyond en_US.
- A generic, hardware-agnostic dracut initrd with the Live root modules enabled.
- Standard Fedora Live layout produced by lorax (LiveOS/squashfs.img, images/pxeboot/, EFI + BIOS bootloaders).

It is a starting point, not a finished desktop. Add your desktop and packages by hand in the chroot, or in Cubic afterwards.

## Requirements

- A **Fedora** host (the builder checks ID=fedora in /etc/os-release and refuses other distributions).
- Run as a normal user with sudo (never as root directly).
- Host packages (installed automatically by make bootstrap if missing): dnf, lorax, dracut, squashfs-tools, xorriso, mtools, dosfstools, e2fsprogs, isomd5sum, rpm, gnupg2, curl, wget, util-linux, whiptail.
- Network access to the Fedora mirrors (or to your configured custom repo).

## Quick start

```
make bootstrap     # verify host OS and install dependencies
make customize     # optional: set name, version, Fedora release, custom repo (TUI)
make menuconfig    # optional: fine-grained editing of args.sh (TUI)
make               # full build: rootfs + ISO, written to dist/
```

Or build the rootfs first and customize it interactively before packing:

```
make chroot        # create the rootfs from scratch if needed, then enter chroot
# install a desktop, adjust configs, type exit to leave the chroot
make iso           # repack the customized rootfs into dist/*.iso
```

Then boot the ISO from dist/ to verify it, or open it in Cubic to customize.

## CI build on GitHub

.github/workflows/build-iso.yml builds the minimal ISO on a GitHub-hosted runner. Because GitHub runners are Ubuntu while this builder requires a Fedora host, the workflow runs the whole build inside a privileged Fedora container. Trigger it manually from the Actions tab with Run workflow, or push to main/master. The manual dispatch lets you choose the Fedora release (default 45) and the SquashFS compression. Download the finished ISO from the workflow run's Artifacts section; downloaded RPMs are cached between runs. Nothing is published as a GitHub release automatically.

## Workflows

There are three entry points with deliberately different behaviour:

- make   — full build. Creates the rootfs, runs the mods, then packs the rootfs and produces the ISO in one go.
- make chroot — customization only. If no rootfs exists yet, it builds the rootfs first, then drops you into an interactive chroot. It does NOT rebuild the initrd, does NOT compress a squashfs, and does NOT produce an ISO. All changes stay in new_building_os/.
- make iso — packing only. Takes the (possibly hand-modified) rootfs, regenerates the dracut initrd from that FINAL rootfs, packs it into a filesystem image, and produces the ISO via livemedia-creator. This is the only path that writes a squashfs/ISO after a chroot session.

The intended loop is: make chroot (creates the rootfs from scratch if none exists; install a desktop, tweak config, exit) → make iso (repack). Alternatively, run make once to create a complete minimal ISO. Because the initrd is regenerated from the final rootfs every time, there is no stale-initrd problem even if a desktop install rebuilt dracut with host-only settings.

## Configuration (args.sh)

All settings live in args.sh. make customize and make menuconfig edit this file through a terminal UI; manual editing also works.

- TARGET_FEDORA_VERSION — Fedora release number to build (e.g. 43) or rawhide. The host may run a different release when ALLOW_CROSS_VERSION_BUILD=1.
- ALLOW_CROSS_VERSION_BUILD — allow host release != target release (default 1; dnf --installroot handles cross-release roots well).
- FEDORA_MIRROR — mirror host used for the Fedora metalink (default mirrors.fedoraproject.org).
- TARGET_NAME — lowercase system name, also the ISO marker file name and hostname.
- TARGET_BUSINESS_NAME — display name in the boot menu and ISO metadata.
- TARGET_BUILD_VERSION — version string used in the ISO file name.
- TARGET_ARCH — x86_64 or aarch64.
- CUSTOM_DNF_REPO / CUSTOM_DNF_KEY_URL / CUSTOM_DNF_KEY_FILE / CUSTOM_DNF_REPO_PATH — optional signed repository added to the rootfs; its key is imported with rpm --import.
- KEEP_DOWNLOADED_RPMS — keep downloaded .rpm files between builds (default 1, recommended). The cache directory is bind-mounted into the chroot so downloads land there directly and survive an interrupted build.
- DNF_CACHE_DIR — persistent RPM cache directory (default dnf-cache/).
- SQUASHFS_COMPRESSION — xz (default), zstd, gzip, lzo or lz4. Passed to livemedia-creator via --compression (with an xz/zstd tuning argument through --compress-arg). xz is passed explicitly by default.

Most of these values can also be set as environment variables; the CI workflow uses this to build Fedora 45 without editing args.sh.

## How the build works

1. Bootstrap: dnf --installroot creates new_building_os/ for the target Fedora release. Fedora signing keys and the optional custom repo key are installed; cached RPMs are restored so downloads are reused.
2. Mods: /root/mods/install_all_mods.sh runs inside the chroot. Each numbered mods/*/install.sh runs in order: base packages, hostname, machine id, Live helpers, locale, NetworkManager, shutdown tuning, cleanup. There is deliberately no casper/initrd module: dracut is generated at packing time instead.
3. Initrd self-heal: on the ISO path, rebuild_dracut_initrd_from_rootfs runs dracut from the final rootfs with hostonly disabled and dmsquash-live added. If dmsquash-live is missing it force-adds it and re-checks; the build fails only if the module is genuinely unavailable.
4. Packing: the rootfs is written into an ext4 filesystem image (fsimg/rootfs.img) with slack space for post-chroot growth. livemedia-creator --make-iso --fs-image turns that image into the final bootable ISO with lorax.
5. Output: the ISO and its .sha256 are written to dist/. An isomd5 checksum is embedded when implantisomd5 is available.

The minimal.ks kickstart is still required: even though the Anaconda install stage is skipped, livemedia-creator reads its / partition size and checks for dracut-live while building the ISO. It also documents the base package set installed by mod 01. The default build does not need a boot.iso: it builds the rootfs with dnf and hands the finished filesystem image to lorax.

## Caching and cleanup

- RPMs downloaded in the chroot go straight into the persistent cache via a bind mount, and are unmounted before packing so host cache files never enter the squashfs.
- make clean removes new_building_os/, image/, fsimg/ and dist/ but preserves downloaded RPMs in the cache first.
- Startup stale-mount detection warns about leftover binds from an interrupted build.

## Notes and limitations

- The host must be Fedora. The lorax toolchain and the signed shim/GRUB payloads are taken from Fedora packages, so the separate signed-bootloader download stage used by Ubuntu builds is not needed.
- Fedora 45's grub2-efi-x64 no longer ships gcdx64.efi (generated by a %posttrans script that dnf --installroot never runs). lorax 45.x needs it to create EFI/BOOT, so the build regenerates gcd*.efi with grub2-mkimage (prefix /EFI/BOOT) from grub2-efi-*-modules during initrd rebuild. It is unsigned, so Secure Boot must be disabled or the key enrolled; this minimal base is intended for later customization anyway.
- Fedora Live uses dracut + dmsquash-live, not casper. Do not add boot=casper or Ubuntu-style rd.live.* parameters; lorax writes the correct root=live:CDLABEL=... configuration into the ISO.
- Adding a heavy desktop in the chroot increases the rootfs size; the packing step adds 25% slack plus 512 MiB, which is normally enough, but very large desktops may need a bigger margin in pack_rootfs_to_fsimage.
- aarch64 output is UEFI-oriented, matching Fedora's own media.

---

# Fedora Mini — 最小化 Fedora Live 底座构建器

这是一套脚本驱动的小型构建器，产出一个 **最小化 Fedora Live ISO**，作为后续定制的干净底座（例如配合支持 Fedora 的 Cubic）。它使用 Fedora 原生工具链：用 dnf --installroot 构建根文件系统，用 lorax / livemedia-creator 生成可启动 ISO，Initrd 由 dracut 生成并带 dmsquash-live 模块。

本项目派生自 AnduinOS-2，已从 Ubuntu/casper 技术栈改造为 Fedora/dracut/lorax 技术栈。

图形化后处理请使用支持 Fedora 的 Cubic 分支：https://github.com/mayloglog/cubic_fedora

## ISO 内容

- 仅 Fedora 基础包（fedora-release、kernel-core、dracut + dracut-config-generic + dracut-live、NetworkManager、核心命令行工具、GRUB/UEFI 引导程序：grub2-pc、grub2-efi-x64、shim-x64）。
- 无桌面环境、无品牌元素、除 en_US 外无语言包。
- 通用、与硬件无关的 dracut initrd，启用 Live 根文件系统模块。
- 由 lorax 生成的标准 Fedora Live 布局（LiveOS/squashfs.img、images/pxeboot/、EFI + BIOS 引导程序）。

它是起点，不是成品桌面。可在 chroot 中或之后用 Cubic 手动添加桌面和软件包。

## 要求

- Fedora 宿主机（构建器会检查 /etc/os-release 中的 ID=fedora，其他发行版会被拒绝）。
- 以普通用户配合 sudo 运行（不要直接用 root）。
- 宿主机软件包（缺失时 make bootstrap 会自动安装）：dnf、lorax、dracut、squashfs-tools、xorriso、mtools、dosfstools、e2fsprogs、isomd5sum、rpm、gnupg2、curl、wget、util-linux、whiptail。
- 能访问 Fedora 镜像（或配置的自定义仓库）。

## 快速开始

```
make bootstrap     # 检查宿主环境并安装依赖
make customize     # 可选：设置名称、版本、Fedora 版本、自定义仓库（TUI）
make menuconfig    # 可选：细粒度编辑 args.sh（TUI）
make               # 完整构建：rootfs + ISO，输出到 dist/
```

或者先构建 rootfs 并进入 chroot 定制，之后再打包：

```
make chroot        # 若尚无 rootfs 则从零构建，然后进入 chroot
# 在 chroot 中安装桌面、调整配置，完成后输入 exit 退出
make iso           # 把定制后的 rootfs 重新打包为 dist/*.iso
```

从 dist/ 启动 ISO 验证，或用 Cubic 打开继续定制。

## GitHub 自动构建

.github/workflows/build-iso.yml 会在 GitHub 托管 runner 上构建最小化 ISO。由于 GitHub runner 是 Ubuntu，而本项目要求 Fedora 宿主，工作流会把整个构建放进一个特权 Fedora 容器中执行。可以在 Actions 页面手动触发 Run workflow，或推送到 main/master 自动触发。手动触发时可选择 Fedora 版本（默认 45）和 SquashFS 压缩算法。构建完成后从该次运行的 Artifacts 下载 ISO；下载的 RPM 会在多次运行间复用缓存。不会自动发布 GitHub Release。

## 工作流

三个入口的行为有意区分：

- make —— 完整构建。创建 rootfs、执行 mods，然后打包 rootfs 并一次性生成 ISO。
- make chroot —— 仅定制。若尚无 rootfs，会先构建 rootfs，然后进入交互式 chroot。它不会重建 initrd、不会压缩 squashfs、也不会生成 ISO。所有改动保留在 new_building_os/ 中。
- make iso —— 仅打包。拿到（可能已手工修改的）rootfs，从最终 rootfs 重新生成 dracut initrd，打包成文件系统镜像，再通过 livemedia-creator 生成 ISO。这是 chroot 会话之后唯一会写入 squashfs/ISO 的路径。

推荐流程：make chroot（若尚无 rootfs 则从零构建；装桌面、改配置、退出）→ make iso（重新打包）。也可以直接执行 make 一次性生成完整的最小化 ISO。由于每次都从最终 rootfs 重新生成 initrd，即使桌面安装把 dracut 重建为 host-only，也不会出现 initrd 过期的问题。

## 配置（args.sh）

所有设置都在 args.sh 中。make customize 和 make menuconfig 通过终端界面编辑该文件，也可手动编辑。

- TARGET_FEDORA_VERSION —— 要构建的 Fedora 版本号（如 43）或 rawhide。当 ALLOW_CROSS_VERSION_BUILD=1 时，宿主机版本可以不同。
- ALLOW_CROSS_VERSION_BUILD —— 允许宿主版本与目标版本不同（默认 1；dnf --installroot 能很好地处理跨版本根）。
- FEDORA_MIRROR —— 用于 Fedora metalink 的镜像主机（默认 mirrors.fedoraproject.org）。
- TARGET_NAME —— 小写系统名，同时作为 ISO 标记文件名和主机名。
- TARGET_BUSINESS_NAME —— 启动菜单与 ISO 元数据中的显示名。
- TARGET_BUILD_VERSION —— 用于 ISO 文件名的版本字符串。
- TARGET_ARCH —— x86_64 或 aarch64。
- CUSTOM_DNF_REPO / CUSTOM_DNF_KEY_URL / CUSTOM_DNF_KEY_FILE / CUSTOM_DNF_REPO_PATH —— 可选的签名仓库，添加到 rootfs；其 key 通过 rpm --import 导入。
- KEEP_DOWNLOADED_RPMS —— 在多次构建间保留下载的 .rpm（默认 1，推荐）。缓存目录通过 bind mount 挂进 chroot，下载直接落入其中，中断的构建可续跑。
- DNF_CACHE_DIR —— 持久化 RPM 缓存目录（默认 dnf-cache/）。
- SQUASHFS_COMPRESSION —— xz（默认）、zstd、gzip、lzo 或 lz4。通过 livemedia-creator 的 --compression 传入（xz/zstd 的调参通过 --compress-arg）；默认显式传入 xz。

这些配置大多也可以用环境变量覆盖，CI 工作流就是通过这种方式在不修改 args.sh 的情况下构建 Fedora 45。

## 构建原理

1. 引导：dnf --installroot 为目标 Fedora 版本创建 new_building_os/。安装 Fedora 签名 key 与可选的自定义仓库 key，并恢复缓存的 RPM 以复用下载。
2. Mods：在 chroot 内执行 /root/mods/install_all_mods.sh。各编号 mods/*/install.sh 依次运行：基础包、主机名、machine id、Live 辅助工具、语言、NetworkManager、关机调优、清理。刻意没有 casper/initrd 模块：dracut 在打包阶段生成。
3. Initrd 自愈：在 ISO 路径上，从最终 rootfs 以关闭 hostonly、添加 dmsquash-live 的方式运行 dracut。若 dmsquash-live 缺失则强制添加并复查；只有模块确实不可用时才失败。
4. 打包：rootfs 写入 ext4 文件系统镜像（fsimg/rootfs.img），预留空间供 chroot 后增长。livemedia-creator --make-iso --fs-image 将该镜像转成最终可启动 ISO。
5. 输出：ISO 及其 .sha256 写入 dist/。implantisomd5 可用时会嵌入 isomd5 校验值。

minimal.ks kickstart 仍然必需：即使跳过 Anaconda install stage，livemedia-creator 在生成 ISO 时仍会读取其中的 / 分区大小并检查 dracut-live。它同时记录 mod 01 安装的基础包集合。默认构建不需要 boot.iso：它用 dnf 构建 rootfs，再把完成的文件系统镜像交给 lorax。

## 缓存与清理

- chroot 中下载的 RPM 通过 bind mount 直接进入持久化缓存，并在打包前卸载，确保宿主缓存文件不会进入 squashfs。
- make clean 会删除 new_building_os/、image/、fsimg/ 和 dist/，但会先保留下载的 RPM 到缓存中。
- 启动时的残留挂载检测会对中断构建遗留的挂载给出警告。

## 说明与限制

- 宿主必须是 Fedora。lorax 工具链与签名 shim/GRUB 载荷都取自 Fedora 软件包，因此不需要 Ubuntu 构建中那套单独的签名引导程序下载阶段。
- Fedora 45 的 grub2-efi-x64 已不再自带 gcdx64.efi（改由 %posttrans 生成，而 dnf --installroot 不会执行），但 lorax 45.x 需要它来创建 EFI/BOOT。因此构建时会在重建 initrd 阶段用 grub2-mkimage 从 grub2-efi-*-modules 重新生成 gcd*.efi（prefix 为 /EFI/BOOT）。该文件未签名，Secure Boot 需关闭或预先登记密钥；这个最小底座本身也留待后续定制。
- Fedora Live 使用 dracut + dmsquash-live，而非 casper。不要添加 boot=casper 或 Ubuntu 风格的 rd.live.* 参数；lorax 会在 ISO 中写入正确的 root=live:CDLABEL=... 配置。
- 在 chroot 中添加大型桌面会增大 rootfs；打包阶段增加 25% 冗余加 512 MiB，通常足够，但超大桌面可能需要在 pack_rootfs_to_fsimage 中加大余量。
- aarch64 输出面向 UEFI，与 Fedora 官方介质一致。
