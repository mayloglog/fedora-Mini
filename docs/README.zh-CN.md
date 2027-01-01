# Fedora Mini — 最小化 Fedora Live 底座构建器

> 语言 / Language: [English](../README.md) | 中文

Fedora Mini 的目标是为了让普通用户、用最少的命令也可以轻松产出一个小巧的 Fedora Live ISO，作为使用支持 Fedora 的 [Cubic-fedora](https://github.com/mayloglog/cubic_fedora) 分支定制或者直接在chroot中定制的干净起点，特别适合于想要自己定制Linux，并生成可安装ISO用于批量部署的用户。它派生自 AnduinOS-2，改用 Fedora 原生工具链构建。
如果你更喜欢定制Ubuntu或Arch/Manjaro系统，可以使用我的另两个项目[Ubuntu-Mini](https://github.com/mayloglog/Ubuntu-Mini) 或[arch-mini](https://github.com/mayloglog/arch-mini)  。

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
make cfg            # （=make customize）设置名称、版本、Fedora 版本、渠道、自定义仓库、是否开启 SSH（TUI）
make menuconfig     # 细粒度编辑 args.sh（TUI）
```

也可以先进入 chroot 定制，再打包：

```
make chroot        # 若尚无 rootfs 则先构建，然后进入 chroot
# 安装桌面、调整配置，完成后输入 exit 退出
make iso           # 把定制后的 rootfs 重新打包为 dist/*.iso
```

推荐流程是：`make cfg`自定义系统参数→ `make chroot` 生成极简系统底座并进入chroot环境 →在chroot中安装你自己需要的桌面环境、包，配置你自己的系统设置、工作环境→ 退出`chroot`，使用 `make ISO`打包成ISO。

直接执行 `make` 则可一步生成完整的最小化 ISO。

从 dist/ 启动 ISO 验证，或用 Cubic-fedora 打开继续定制。

默认生成的是**纯控制台 ISO**：Live 控制台账号为 root 和 liveuser，**密码为空**（在 Password: 提示直接回车即可）。root 由 mods/03-live-account-mod 在构建时配置；liveuser 则由同一模块安装的 create-live-user.service 在开机时创建，在 wheel 组且 sudo 免密，/home目录每次开机都从 /etc/skel 全新复制。要定制用户配置，把 dotfiles 放进 /etc/skel。

若希望 ISO 开机即可通过 SSH 连接，可在 `make cfg` / `make menuconfig` 中把「Live SSH access」选为 **y**（或设置 `ENABLE_SSH=1`）：`mods/04-ssh-mod` 会安装 openssh-server、开机启用 sshd.service、把 root 密码设为 **`root`** 并允许 root 密码登录（`PermitRootLogin yes`），可直接以 `root`/`root` 登录。该默认密码仅用于调试，装盘或接入不可信网络前务必修改或锁定。默认 `ENABLE_SSH=0` 时不安装 openssh-server、禁用 sshd、root 保持空密码。GitHub Actions 手动构建也提供同名的 `enable_ssh` 开关。

切换该开关后**直接执行 `make iso` 即可生效**：打包前 `build.sh` 的 `apply_ssh_option_from_args()` 会按当前 `args.sh` 重新应用 `mods/04-ssh-mod`（装 openssh-server、启用 sshd、root/root、firewalld 放行），不需要重新 `make`。用 Calamares 安装到硬盘后，目标系统仍保留 sshd（若构建时开启），但 `calamares-final` 会锁定 root 并把 `PermitRootLogin` 改为 `prohibit-password`，请改用安装时创建的普通用户 + 密码登录。

## 缓存与清理

- 所有构建时下载的 RPM 包都会保留在 dnf-cache 目录，每次构建都会重复读取，避免下载时网络波动或构建失败的重新下载，也方便重复构建测试。

- chroot 中下载的 RPM 通过 bind mount 直接进入持久化缓存，并在打包前卸载，确保宿主缓存文件不会进入 squashfs。目的是避免因网络波动而重复下载RPM包。

- make clean 会删除 new_building_os/、image/、fsimg/ 和 dist/，但会先保留下载的 RPM 到缓存中。

- 启动时的残留挂载检测会对中断构建遗留的挂载给出警告。

## 配置

所有设置都在 args.sh 中，make customize 和 make menuconfig 通过终端界面编辑它。常用选项：

- TARGET_FEDORA_VERSION — 要构建的 Fedora 版本，或 rawhide（默认 45）。
- FEDORA_CHANNEL — 仓库渠道：`stable`（默认）、`testing`（追加 updates-testing）、`rawhide`（滚动开发分支，会强制 release 为 rawhide）。在 `make cfg` 中选择；build.sh 会据此写入对应的 .repo 文件，真正影响 dnf 安装到的软件包。
- TARGET_NAME / TARGET_BUSINESS_NAME — 系统名称与显示名称。
- TARGET_ARCH — x86_64 或 aarch64。在 `make cfg` 中选择（默认与构建机相同）；aarch64 使用 minimal-aarch64.ks，生成纯 UEFI ISO。
- SQUASHFS_COMPRESSION — xz（默认）、zstd、gzip、lzo 或 lz4。
- KEEP_DOWNLOADED_RPMS — 在多次构建间复用下载的包（默认 1）。
- ENABLE_SSH — `0`（默认）纯控制台、root 空密码；`1` 安装 openssh-server、开机启用 sshd、root 密码设为 `root`。在 `make cfg` / `make menuconfig` 中选择。

大多数设置也可以用环境变量提供，CI 正是通过这种方式在不修改 args.sh 的情况下构建 Fedora 45。

## ISO 内容

- 仅 Fedora 基础包（fedora-release、kernel-core、dracut + dracut-config-generic + dracut-live、NetworkManager、核心命令行工具、按 TARGET_ARCH 匹配的 GRUB/UEFI 引导程序：x86_64 为 grub2-pc、grub2-efi-x64、shim-x64；aarch64 为 grub2-efi-aa64、shim-aa64，无 BIOS 引导）。
- 无桌面环境、无品牌元素、除 en_US 外无语言包。
- 通用、与硬件无关的 dracut initrd，启用 Live 根文件系统模块。
- 由 lorax 生成的标准 Fedora Live 布局（LiveOS/squashfs.img、images/pxeboot/、x86_64 为 EFI + BIOS 引导程序，aarch64 仅 EFI）
- 可选 SSH 服务（`ENABLE_SSH=1`，默认关闭），开启后可用 root/root 登录调试

## 代码介绍

- makefile — 构建入口：make、make chroot、make iso、make clean、make bootstrap。
- build.sh — 创建 rootfs、重建 initrd、打包 ISO 与输出。
- args.sh — 构建配置。
- shared.sh — 公共辅助函数。
- customize.sh / menuconfig.sh — 编辑配置的终端界面。
- clean_all.sh — 清理构建产物，但保留 RPM 缓存。
- minimal.ks / minimal-aarch64.ks — 按 TARGET_ARCH 选择、生成 ISO 时使用的 kickstart。
- mods/ — 在 rootfs 内按顺序执行的定制脚本，以及 install_all_mods.sh。
- keys/ — 存放自定义仓库密钥。
- test/ — 端到端测试脚本：test/test-xfce-build.sh（chroot → XFCE → make iso）和 test/test-cinnamon-build.sh（chroot → 肉桂 → make iso）。
- docs/xfce-customization.md — 在最小 rootfs 上安装 XFCE 的踩坑与注意事项。
- docs/cinnamon-customization.md — 完整肉桂桌面的安装流程与注意事项。
- docs/PITFALLS.zh-CN.md — 中文交接手册：构建 / rootfs / 启动 / 桌面 / CI 踩坑与多机协作流程。
- docs/iso-cleanup.zh-CN.md — 打包 ISO 前的清理清单（日常清理与深度清理，避免带入构建残留与宿主缓存）。
- calamares/ — 可选的 Calamares GUI 安装器（解包 ISO:/LiveOS/squashfs.img），打包与使用见 docs/calamares-installer.zh-CN.md。
- .github/workflows/build-iso.yml — GitHub Actions 手动构建（含 `enable_ssh` 开关）。
- .github/workflows/test-xfce.yml — 执行 XFCE 测试并把测试 ISO 作为构建产物输出。
- .github/workflows/test-cinnamon.yml — 执行肉桂测试并把测试 ISO 作为构建产物输出。

## 许可证

GPL-3.0。本项目派生自采用 GPL-3.0 许可的 AnduinOS-2。安装进生成 ISO 的软件包保留各自上游的许可证。
