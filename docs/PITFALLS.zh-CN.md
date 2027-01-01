# Fedora-Mini 开发与构建避坑指南（中文）

> 适用对象：在多台机器上继续推进本项目的自己 / 协作者 / 其他 AI 开发助手。
> 本文只记录**实际踩过的坑**与**当前代码中已固化的对策**，不重复 README 的基础用法。
> 对应代码状态：以撰写本文时的 HEAD 为准（2026-12-13，`main` 与 `origin/main` 同步）；2026-12-11 之后的提交只改了 README 和本文，构建脚本未变。
> 2027-01-01 增补：`build.sh` 新增 `apply_ssh_option_from_args()`（`make iso` 也会按当前 `ENABLE_SSH` 重放 `04-ssh-mod`），`mods/04-ssh-mod/install.sh` 增加 firewalld 放行；对应 [F5](#f5-选了-live-ssh-却没装上-openssh-server)。
> 仓库：`https://github.com/mayloglog/fedora-Mini.git`，分支 `main`。

---

## 快速索引

| 现象 / 需求 | 原因归类 | 章节 |
|---|---|---|
| 新机器接手 / 读哪些文件 | 交接 | [交接检查清单](#交接检查清单) |
| push 被拒、429/502/TLS、token | Git 协作 | [A. Git 协作与多机同步](#a-git-协作与多机同步) |
| 权限位噪音、CRLF、误提交构建产物 | 工作区 | [B. 工作区与文件管理](#b-工作区与文件管理) |
| TUI 看不清、按钮焦点没提示 | whiptail/newt | [C. TUI / 交互](#c-tui--交互) |
| `make chroot` 不出 ISO、改动没进镜像 | 命令语义 | [D. 构建命令语义](#d-构建命令语义) |
| 宿主缺 `mkfs.ext4` / `lorax` 等 | 依赖 | [D1](#d1-bootstrap-只在-make-里跑) |
| `moddep.lst` / `iproute2` / GPG key 找不到 | 包名与路径 | [D5](#d5-早期-rootfs-引导的三个包名--路径坑12-09-白天修复) |
| 启动时 `Media check failed` | Lorax 模板 | [E. ISO 启动与 Lorax 模板](#e-iso-启动与-lorax-模板) |
| Hyper-V / VMware / VirtualBox / QEMU / Xen 下卡在找 Live 卷 | 虚拟机 initrd 驱动 | [E4](#e4-虚拟机启动hyper-v-与其他-hypervisor-的存储驱动) |
| 启动到图形但无登录提示 / audit 刷屏 | rootfs 服务 | [F. rootfs 与服务](#f-rootfs-与服务) |
| 账号密码都对却 `Login incorrect` / liveuser 看不到 | PAM / Live 用户 | [F1](#f1-live-账号开机创建而不是构建时创建) |
| 想让 ISO 开机可 SSH / root 密码是什么 | `ENABLE_SSH` 开关 | [F1](#f1-live-账号开机创建而不是构建时创建) / [F3](#f3-到达-grapicaltarget-但没有任何登录提示假死) |
| 选了 Live SSH 却没装 openssh-server / 装盘后连不上 | SSH 开关重放 | [F5](#f5-选了-live-ssh-却没装上-openssh-server) |
| 桌面弹 `Unable to contact settings server` | XFCE D-Bus | [G. 桌面定制](#g-桌面定制) |
| 肉桂窗口没标题栏 / `Cri-3.0.typelib` | 肉桂 | [G2](#g2-肉桂-cinnamon) |
| 肉桂 Nemo 右键「以 root 打开」没反应 / 不弹密码框 | 肉桂 polkit | [G2](#g2-肉桂-cinnamon) |
| RPM 重复下载、`make clean` 丢缓存 | 缓存 | [H. RPM 缓存与清理](#h-rpm-缓存与清理) |
| CI 上能过本机不能过 / 反过来 | CI | [I. GitHub Actions](#i-github-actions) |
| 发布 ISO 到 Releases / asset 超 2 GiB / 同 tag 重跑 | 发版 CI | [I2. 发版工作流 release-iso.yml](#i2-发版工作流-release-isoyml) |
| 不要照搬 Ubuntu-Mini 的做法 | 项目差异 | [J. 与 Ubuntu-Mini 的关键差异](#j-与-ubuntu-mini-的关键差异) |
| 看到历史报错原文，想知道修没修 | 失败日志速查 | [K. CI 历史失败日志速查](#k-ci-历史失败日志速查) |
| 本机没 Fedora / Cubic 定制 / `bash -n` 抓不到的坑 | 本机历史 | [L. 本机开发踩坑补充](#l-本机开发踩坑补充windows-宿主) |
| AI 执行时的行为约束 | 协作规则 | [给 AI 开发助手的硬性规则](#给-ai-开发助手的硬性规则) |

---

## 给 AI 开发助手的硬性规则

以下规则优先级高于"把任务做完"，接手本项目时必须遵守：

1. **执行过程中只要有任何疑问，立即停下并询问用户，不要猜测、不要自行假设后继续。** 包括：不确定该改哪个文件、不确定某个报错是不是失败原因、不确定用户想要哪种方案、日志/代码与笔记不一致且无法判断哪个对。
2. **任何网页、API、文档链接无法访问时立即停下，把网址原样发给用户，请用户手动尝试访问。** 不要猜测网页内容，不要擅自换镜像/换源/绕过后继续实现，也不要把"打不开"当成"内容不存在"。
3. 任何笔记、旧会话、其他项目的经验与当前代码冲突时，以当前代码为准；仍无法判断时按第 1 条停下询问。
4. 不要以"先做了再说"为由跳过验证：`bash -n`、YAML 解析、CI 重跑、启动新 ISO 等该做的确认不能省；无法验证时要明确告诉用户，而不是声称已验证。

---

## A. Git 协作与多机同步

### A1. 基本流程

- 仓库只有 `main` 分支；构建机用普通用户 + 免密 `sudo`，**不要直接用 root 跑 make**。
- 每次开始改动前先确认同步状态：

  ```bash
  git status --short
  git fetch origin
  git rev-list --left-right --count HEAD...origin/main   # 左=本地领先，右=远端领先
  git pull --ff-only origin main
  ```

- 推送被拒（远端有本地没有的提交）且本地也有改动时，保留改动、不产生合并提交：

  ```bash
  git fetch origin
  git reset --soft origin/main
  git commit -m "说明本次改动"
  git push origin main
  ```

- 克隆/推送偶发 429、502、TLS 中断都是暂时性的，**直接重试**即可，不要先改代码。
- token 只在 `git push` 时输入，**不要写进仓库配置或任何文件**。

### A2. 多机接手时先读这些文件

按优先级：

1. `docs/PITFALLS.zh-CN.md`（本文）与 `README.md` / `docs/README.zh-CN.md`；
2. `args.sh`（配置真值源）、`makefile`（命令真值源）、`build.sh`（构建真值源）；
3. `mods/*/install.sh`（rootfs 内实际做的事，按目录名数字顺序执行）；
4. `docs/xfce-customization.md`、`docs/cinnamon-customization.md`（桌面定制）；
5. `test/test-*.sh` 与 `.github/workflows/*.yml`（端到端验收方式）。

**规则**：任何笔记/旧会话与上述代码冲突时，以代码为准；不要按过时描述"修回去"。

---

## B. 工作区与文件管理

### B1. 权限位噪音与 CRLF

- Windows 编辑或不同挂载方式会让 `.sh` 文件出现 `644 → 755` 变化，`git status` 显示已修改但 `git diff` 无内容；也可能引入 `\r`。
- `build.sh` 启动时会调用 `restore_permissions()`，`make fix-perms` 也会做同样的事：`sed -i 's/\r$//'` + `chmod +x`。
- 因此**仓库里的权限位不必手工修**；确认无真实内容改动后用 `git checkout -- .` 恢复噪音即可。
- `mods/install_all_mods.sh` 用 `bash "$mod/install.sh"` 调用，不依赖可执行位。

### B2. 没有 `.gitignore`，提交前必须人工检查

当前仓库**没有 `.gitignore`**。以下都是构建产物/缓存，绝不要提交：

```text
new_building_os/   image/   fsimg/   dist/   lmc-result/   lorax-templates/
dnf-cache/         keys/    test/test-results/   *.iso   *.iso.sha256
.workbuddy/        （本项目数据目录，不要删除，也不要提交）
```

提交前用 `git status --short` 逐项确认；CI 用 `actions/cache` 缓存 `dnf-cache`，不要把它当源码。

---

## C. TUI / 交互

- `shared.sh` 已设置高对比 `NEWT_COLORS`（`acttextbox`/`actlistbox` 等用 `black,yellow` 表示焦点）。
- libnewt **没有针对 whiptail compact button 的焦点配色键**，所谓"让确认按钮高亮"的改法无效；工程故意把按钮设成同色隐藏。
- 统一键盘约定：`DIALOG_KEYS_HINT='Enter = confirm, Esc = exit'`，每个向导首个弹框都要显示它。
- 想改 TUI 可读性时改 `NEWT_COLORS`，不要试图重写按钮焦点逻辑。

---

## D. 构建命令语义

### D1. `bootstrap` 只在 `make` 里跑

`makefile` 的 `current`（默认 `make`）依赖 `bootstrap`，但 **`make chroot` 和 `make iso` 不依赖 bootstrap**。所以：

- 新机器先跑一次 `make bootstrap`（或在 CI 容器里手动装依赖），否则 `make iso` 会在半路报：
  - `sudo: mkfs.ext4: command not found`（缺 `e2fsprogs`）；
  - 后续还会缺 `lorax`、`xorriso`、`isomd5sum` 等。
- 依赖清单以 `makefile` 的 `DEPS` 为准；CI 里必须手工安装同一份：

  ```bash
  dnf -y install \
    sudo util-linux make \
    dnf lorax dracut squashfs-tools xorriso mtools dosfstools \
    e2fsprogs isomd5sum rpm gnupg2 curl wget2-wget whiptail
  ```

- `bootstrap` 还强制要求宿主机是 Fedora (`ID=fedora`)；默认 `ALLOW_CROSS_VERSION_BUILD=1`，允许宿主版本与目标 `TARGET_FEDORA_VERSION` 不同。`args.sh` 默认值是 43，CI 用 45，别把两者混为一谈。

### D2. chroot 与 iso 的职责边界

- `make chroot`：
  - 若 `new_building_os/` 不存在，会先构建 rootfs 到 chroot 阶段，**但不生成 ISO**；
  - 挂载 `/dev`、`/run`、`/proc`、`/sys`、`/dev/pts` 和 RPM 缓存 bind mount，退出时卸载；
  - **不重建 initrd、不打 squashfs**——这是刻意的。
- `make iso`：
  - 要求 `new_building_os/` 和 `fsimg/` 都存在（所以至少先跑过一次 `make` 或 `make chroot` 已构建 rootfs）；
  - 是**唯一的打包点**：从最终 rootfs 重建 dracut initrd → `cleanup_live_image()` → `mkfs.ext4` 打包 `fsimg/rootfs.img` → `livemedia-creator --make-iso` → `dist/*.iso` → `implantisomd5 --force` → `.sha256`。
  - 挂载 rootfs 后先调用 `apply_ssh_option_from_args()`，按当前 `args.sh` 的 `ENABLE_SSH` 重放 `mods/04-ssh-mod`（见 [F5](#f5-选了-live-ssh-却没装上-openssh-server)）；这是让 `make iso` 也能切换 SSH 开关的必要步骤，不要删。
- 结论：**chroot 里改完必须 `make iso`**；只跑 `make chroot` 永远不会更新 ISO。

### D3. `livemedia-creator` / lorax 的隐性要求

- `--resultdir` **运行前不能存在**，lmc 自己创建。`prepare_iso_directory()` 会先 `sudo rm -rf lmc-result`；不要手动预建它。
- `minimal.ks` 在 `--fs-image` 模式下仍被 lmc 读取（取 `/` 分区大小、检查 `dracut-live`），但 `rootpw`、`authselect`、`lang` 等 Anaconda/kickstart 指令**不执行**；账号/PAM 只能靠 `mods/03`。
- `part / --size=2048` 只是大小提示，不要删。
- ISO 卷标固定为 `FEDORA_LIVE`，dracut 生成的 grub 用 `root=live:CDLABEL=FEDORA_LIVE`；不要跟 `TARGET_NAME` 混淆，也不要随意改。

### D4. initrd 与 EFI 自愈（不要"优化"掉）

`rebuild_dracut_initrd_from_rootfs()` 在每次 `make` / `make iso` 从**最终 rootfs** 重建 initrd，修了几个真实坑：

- `dnf --installroot` 不跑 `kernel-install` `%post`，没有 `/boot/vmlinuz-*`；lmc 的 `findkernels` 只扫 `/boot`，会报 `No kernels found`。脚本从 `/lib/modules/<kver>/vmlinuz` 复制出正确文件名。
- Fedora 45 的签名 EFI 加载器在独立的 `grub2-efi-x64-cdboot` 子包；lorax 只有在 rootfs 里找到 `gcd*.efi` 才会生成 `EFI/BOOT`。`ensure_live_gcd_efi()` 从 `/usr/lib/efi/grub2` 恢复官方 **pesign 签名**文件。
- **不要用 `grub2-mkimage` 自己重建** `gcd*.efi`：会丢签名、完整模块集和 SBAT 元数据。
- dracut 配置 `hostonly="no"` + `add_dracutmodules+=" dmsquash-live "`，确保 initrd 与硬件无关；`rebuild.sh` 还会按实际内核模块动态追加 `add_drivers+=" ... "` 固定虚拟机存储/网络驱动（见 [E4](#e4-虚拟机启动hyper-v-与其他-hypervisor-的存储驱动)），不依赖 `hostonly="no"` 的默认行为。
- `has_live_module()` 先抓完整 `lsinitrd -m` 输出再 grep：因为脚本开了 `pipefail`，用 `grep -q` 会让 `lsinitrd` 收到 SIGPIPE，导致明明找到了模块却判失败。不要改回 `grep -q`。
- 若 `lsinitrd` 无法确认但 `dracut --list-modules` 有 `dmsquash-live`，只警告不阻断（lorax 会再生成一次）；只有模块压根没装才失败。

### D5. 早期 rootfs 引导的三个包名 / 路径坑（12-09 白天修复）

这几条是 12-09 白天在另一台机器上连续修出来的，当前代码已固化，别改回去：

- **GPG key 路径变了**：新版 Fedora repo 的 `gpgkey` 指向 `/usr/share/distribution-gpg-keys/fedora/RPM-GPG-KEY-fedora-$releasever-primary`，旧的 `/etc/pki/rpm-gpg/` 路径不再自带。必须安装 `distribution-gpg-keys`，并建兼容软链把 key 从新路径链回 `/etc/pki/rpm-gpg/`（否则 host 侧 dnf 建缓存时 key 找不到）。
- **包名是 `iproute` 不是 `iproute2`**：Fedora 里提供 `ip` 命令的包叫 `iproute`，写 `iproute2` 会装不上。
- **BIOS 引导必须有 `grub2-pc`**：lorax 的 `x86.tmpl` 用 `grub2-mkimage -d <imgutils>/usr/lib/grub/i386-pc` 生成 Eltorito 镜像，而模块是从 rootfs 拷出来的。没有 `grub2-pc`（→ `grub2-pc-modules`）会报 `cannot open .../i386-pc/moddep.lst`。`mods/01` 按 `TARGET_ARCH` 选引导包（`x86_64`: `grub2-pc grub2-efi-x64 shim-x64`；`aarch64`: `grub2-efi-aa64 shim-aa64`）。

---

## E. ISO 启动与 Lorax 模板

### E1. 默认启动项触发 `Media check failed`

- Lorax 模板写死 `set default="1"`（第二项是 "Test this media & start ..."），内核参数含 `rd.live.check`。
- 自建 hybrid ISO/GPT 镜像在 VirtualBox 里经 `/dev/disk/by-label/...` 校验时可能只检查分区，误报 FAIL。
- 已固化在 `prepare_lorax_templates()`（`build.sh`）：
  1. 复制 `/usr/share/lorax/templates.d/*` 到 `lorax-templates/`；
  2. `grub2-*.cfg` 里 `set default="1"` → `0`；
  3. **遍历整个模板树的所有文本文件**（不止 GRUB，还有 `config_files/x86/isolinux.cfg`）删除 `rd.live.check`；
  4. 从 `grub2-*.cfg` / `isolinux.cfg` 删除 `quiet`、`rhgb`，追加 `audit=0 loglevel=4`，把旧菜单项改名为 `... (no media check)`；
  5. 构建前断言整个模板树无 `rd.live.check` 残留，否则直接失败；
  6. `livemedia-creator` 传 `--lorax-templates "$LORAX_TEMPLATE_DIR"`。
- `lorax-templates/` 是生成物，`make clean` 会删除；不要手工编辑它，改 `build.sh`。
- **仍看到 media check 报错 = 启动的是旧 ISO**。验证方式（假设你的挂载路径为 `/mnt`，请按实际替换）：

  ```bash
  sudo mount -o loop dist/*.iso /mnt
  grep -R 'rd.live.check\|set default' /mnt/boot/grub2/grub.cfg /mnt/EFI/BOOT/grub.cfg
  ```

  应为 `set default="0"` 且无 `rd.live.check`。

### E2. 去掉 `quiet` 后的 audit 刷屏

- 最小化镜像没有 auditd，内核把 `unit=... res=success` 审计事件打到控制台，覆盖登录提示。
- 对策就是 E1 第 4 步的 `audit=0 loglevel=4`：保留 systemd 状态，过滤 audit 噪声。**不要为了"安静"把 `quiet` 加回去**，那会重新藏掉真实错误。
- 临时排查旧 ISO：GRUB 编辑 `linux ...` 行尾加 `audit=0 loglevel=4`；要 root shell 可加 `init=/bin/bash` 或 `systemd.unit=rescue.target`。

### E3. 不要照搬 Ubuntu 的 `boot=casper` / `iso-scan/filename`

本项目是 Fedora 原生 dracut + `dmsquash-live` 启动栈，不是 casper。GRUB 里是 `root=live:CDLABEL=FEDORA_LIVE`；加 `iso-scan/filename` 或 `boot=casper` 只会把启动弄坏。

### E4. 虚拟机启动：Hyper-V 与其他 Hypervisor 的存储驱动

> 来源：对照 [arch-mini 的 Hyper-V 坑](../arch-mini/docs/PITFALLS.zh-CN.md) 自查后加固；**尚未在各虚拟机实机启动验证**，下面记录的是配置层面的风险与当前固化对策。

- **arch-mini 的症状**：同一 ISO 在 VirtualBox 能启动，在 Hyper-V Gen 2（虚拟 DVD 走合成 SCSI）却卡在 `Waiting 10 seconds for device /dev/disk/by-uuid/<ISO_UUID>`，随后落入 `rootfs ~#`；根因是 `mkinitcpio autodetect` 只看到构建宿主的设备，initramfs 缺 `hv_vmbus` / `hv_storvsc`。`tdx: TDX not supported by the host platform` 是无关提示。
- **本项目的差异与风险**：dracut 配置 `hostonly="no"` 且安装了 `dracut-config-generic`，默认会纳入通用驱动，**不存在 `autodetect` 那种必然失败的根因**；但原先没有显式 `add_drivers`，也没有 `lsinitrd` 对 `hv_*` 的校验，属于"靠默认行为生效、无防回归保障"。若真缺合成存储驱动，症状是 dracut 卡在 `root=live:CDLABEL=FEDORA_LIVE` 后掉紧急 shell（不是 casper 的 `(initramfs)`）。
- **当前对策**：`rebuild_dracut_initrd_from_rootfs()` 生成的 `rebuild.sh` 在 `/etc/dracut.conf.d/99-fedora-live.conf` 追加 `add_drivers+=" ... "`，涵盖 `hv_vmbus hv_storvsc hv_netvsc`（`hv_vmbus` 排最前）、VMware（`vmw_pvscsi vmxnet3 mptspi mptsas`）、QEMU/KVM（`virtio_blk virtio_scsi virtio_pci virtio_net`）、`nvme`、Xen（`xen_blkfront xen_netfront`）及 `sd_mod sr_mod cdrom`。驱动列表按 `/lib/modules/$kernel_version` 实际存在的 `.ko*` 动态筛选，aarch64 上不会写入不存在的模块；不要加内核未编译的 `hv_blkvsc`（Hyper-V 合成 DVD/磁盘由 `hv_storvsc` 提供）。
- **构建期验证**：`rebuild.sh` 末尾用 `lsinitrd` 打印最终 initrd 中实际包含的 `hv_*` / `vmw_pvscsi` / `virtio_blk` / `xen_blkfront` / `nvme` / `sd_mod` / `sr_mod`，可直接从构建日志核对。注意 `lorax`/`livemedia-creator` 还会为 ISO 再生成一次 Live initrd；若需核对**最终 ISO** 里的驱动，请挂载 ISO 后对其 `images/pxeboot/initrd.img` 跑 `lsinitrd`。
- **引导封装自查**：x86_64 由 lorax 生成 BIOS + UEFI 双引导（签名 `gcdx64.efi` → `EFI/BOOT/grubx64.efi`），覆盖 VirtualBox/VMware/Hyper-V Gen 1/Gen 2；aarch64 为纯 UEFI（`gcdaa64.efi`），Hyper-V Gen 2 on ARM 同样依赖上述 `hv_*` 驱动。

---

## F. rootfs 与服务

### F1. Live 账号开机创建，而不是构建时创建

这是最容易误判的一点：

- `root`：默认（`ENABLE_SSH=0`）为空密码，由 `mods/03-live-account-mod` 在构建时 `passwd -d root`，纯控制台登录；若开启 SSH（`ENABLE_SSH=1`），`mods/04-ssh-mod` 会在 mod 03 之后用 `chpasswd` 把 root 密码设为 **`root`**、启用 `sshd.service` 并写入 `PermitRootLogin yes` / `PasswordAuthentication yes`（`nullok` 仍保留给 liveuser）。
- `liveuser`：**构建时不存在**。`create-live-user.service`（mods/03 安装，`Before=display-manager.service systemd-user-sessions.service getty@.service`）在开机时运行 `/usr/local/sbin/create-live-user`：
  - `useradd -m -G wheel,autologin liveuser` → 从 `/etc/skel` 复制家目录；
  - `passwd -d liveuser`；
  - `restorecon` 修正 SELinux 标签；
  - `/etc/sudoers.d/10-liveuser-live` 预置免密 sudo。
- 因此在 chroot / Cubic 里 `id liveuser` 失败是**正常的**，不要"补建"账号；要定制用户初始文件就放进 `/etc/skel`。
- 旧的 `fedora` 账号和 `/etc/sudoers.d/10-fedora-live` 已被 mod 03 主动删除，autologin 配置必须用 `liveuser`。
- rootfs 是只读 squashfs + 内存 overlay，每次启动都是干净家目录。

### F2. 登录失败：`Login incorrect` 即使密码对

- `login(1)` 走 PAM，但 authselect 的 `/etc/pam.d/system-auth` 是 `%ghost` 生成文件；`dnf --installroot` 不生成它，`minimal.ks` 的 `authselect --useshadow` 也不执行。
- mod 03 已处理：
  - `authselect list` 探测 `minimal` / `local` profile 并 `select --force`；
  - 失败时回退手写仅用 `pam_unix.so`（不引用未安装的 `pam_pwquality`）的本地栈；
  - 断言 `/etc/pam.d/system-auth` 存在；
  - `pam_unix.so` 强制加 `nullok`，否则空密码被 PAM 拒绝。
- 排查登录问题时先看 `/etc/pam.d/system-auth` / `password-auth` 是否有 `nullok`，再看账号是否真的存在。

### F3. 到达 `graphical.target` 但没有任何登录提示（假死）

- `dnf --installroot` 不应用 systemd presets，rootfs 里没启用 getty。
- `mods/85-cleanup-mod/install.sh` 已 `systemctl enable getty@tty1.service serial-getty@ttyS0.service`。装了显示管理器后 getty 只是回退，互不冲突。
- 同 mod 还清空 machine-id。SSH 监听由 `mods/04-ssh-mod` 按 `ENABLE_SSH` 决定：默认 `0` 禁用 `sshd.service` / `sshd.socket` 且 root 空密码；设为 `1` 则安装 openssh-server、启用 `sshd.service`、root 密码 `root` 并允许 root 密码登录。设置入口为 `make cfg` / `make menuconfig`，CI 手动构建的 `enable_ssh` 开关等价于此变量。

### F4. 传给 chroot 的环境变量不完整

`apply_mods()` 显式传 `TARGET_FEDORA_VERSION`、`TARGET_NAME`、`TARGET_BUSINESS_NAME`、`TARGET_BUILD_VERSION`、`ENABLE_SSH`。其他只通过环境变量设置的 `args.sh` 项（如 `FEDORA_MIRROR`、自定义仓库变量）在 mod 里会回退到复制进去的 `args.sh` 默认值。

- **需要 mod 看到的配置就写进 `args.sh`**，不要只在 CI 里 `export`。
- 复制进去的脚本在 `/root/mods/`；`install_all_mods.sh` 按目录名数字顺序执行。

### F5. 选了 Live SSH 却没装上 openssh-server

- **现象**：在 `make cfg` / `make menuconfig` 里把 Live SSH 选为 **y** 后只跑了 `make iso`（或先 `make` 再改配置再 `make iso`），产出的 ISO 或 Calamares 安装后的系统里 `rpm -q openssh-server` 仍是「未安装」，VBox NAT 2222→22 连接被 `Connection reset by peer`。
- **原因**：`make iso` 只做 `finalize_and_build_iso()` 打包，**不重跑 `apply_mods()`**；`mods/04-ssh-mod` 只在 `make` / 首次 `make chroot` 建 rootfs 时执行。以前改完 `ENABLE_SSH` 必须重新 `make` 才生效。
- **现版修复**：`finalize_and_build_iso()` 挂载 rootfs 后先调用 `apply_ssh_option_from_args()`，把最新的 `mods/` 同步进 rootfs 并按当前 `args.sh` 重跑 `04-ssh-mod`（装 openssh-server、enable sshd、root/root、`PermitRootLogin yes`、有 firewalld 时 `firewall-offline-cmd --add-service=ssh`），`ENABLE_SSH=0` 同样会把 sshd 关掉，双向幂等；所以切换开关后直接 `make iso` 即可。
- **装到硬盘的系统**：若构建 ISO 时开启了 SSH，Calamares 安装后的目标系统会保留 openssh-server 与已启用的 sshd；但 `calamares-final` 会 `passwd -l root` 并把 `PermitRootLogin` 改成 `prohibit-password`，应使用安装时创建的**普通用户 + 密码**登录，root 不能密码 SSH（有意的安全加固）。
- **Cubic 二次打包不走 `mods/`**：在 Cubic 解出的 chroot 里若需要 SSH，要手工执行 `dnf -y install openssh-server`、`systemctl enable sshd.service`、`echo 'PermitRootLogin yes' >> /etc/ssh/sshd_config` 并设 root 密码（或重新走 `make cfg` → `make iso`）。

---

## G. 桌面定制

详细可粘贴流程见 `docs/xfce-customization.md` 和 `docs/cinnamon-customization.md`。这里只记最容易重复踩的坑。

### G1. XFCE：最小化组会漏掉关键组件

- 用 `@^xfce-desktop` + `--setopt=install_weak_deps=False` 时，弱依赖不拉入，必须显式装：
  - `dbus-x11`（提供 `dbus-launch`，否则弹 `Unable to contact settings server`）；
  - `dbus-daemon`、`dbus-tools`；
  - `polkit` + `xfce-polkit`（否则登录后弹 `XFCE PolicyKit Agent` 错误框，agent 无法向 polkitd 注册）；
  - `systemd-pam`（提供 `/usr/lib64/security/pam_systemd.so`；缺失时会话不注册到 `systemd-logind`，`xfce-polkit` 取不到 subject，登录后弹**空白** `XFCE PolicyKit Agent` 错误框，详见 `docs/xfce-customization.md` 第 2 节）；
  - 网络管理：`network-manager-applet`（`nm-applet` 托盘）+ `nm-connection-editor`（Fedora 已不提供 `xfce4-network-manager-plugin`）；
  - `xfce4-taskmanager`、`hardinfo2`（系统监视器 / 系统信息）；
  - `lightdm`、`xorg-x11-server-Xorg`。
- `--installroot` 不应用 presets：`systemctl enable dbus.socket dbus-daemon.service polkit.service lightdm.service` + `systemctl --global enable dbus.socket dbus-daemon.service` 都要做。
- 中文：`dnf -y install langpacks-zh_CN`（**不要**带 `install_weak_deps=False`，否则翻译包是空壳），`printf 'LANG=zh_CN.UTF-8\n' > /etc/locale.conf`。Fedora 装语言包即生成 locale，不需要 `locale-gen`。
- 自动登录：`/etc/lightdm/lightdm.conf.d/50-autologin.conf` 用 `autologin-user=liveuser`、`autologin-user-timeout=0`。`liveuser` 已在 mod 03 加进 `autologin` 组。

### G2. 肉桂（Cinnamon）

- 有两条已验证路径：**完整环境组** `@cinnamon-desktop-environment`（保留弱依赖）和**最小集合**。见 `docs/cinnamon-customization.md`。
- 只装 `cinnamon` 会进桌面但**窗口没有标题栏**：必须显式列出 `muffin`（窗口装饰）、`cinnamon-session`、`cinnamon-themes`、`cjs` 等。
- `Cri-3.0.typelib` 缺失通常是依赖残缺的连锁报错，补齐核心包并 `dnf -y update` 后一般消失；不要去单独找这个 typelib。
- `cinnamon` 包自带 PolicyKit 认证代理（`/usr/share/cinnamon/js/ui/polkitAuthenticationAgent.js` → `PolkitAuthenticationAgent.register()`），**不需要** `xfce-polkit`，但 `polkit.service` 仍要 enable；且它依赖会话注册到 `systemd-logind`，所以 `systemd-pam`（`pam_systemd.so`）**必须显式安装**——缺失时日志报 `Could not get session id for session ... pam_systemd` 与 `Failed to register Polkit Agent`，`loginctl list-sessions` 为空，Nemo 右键「以 root 打开」（`pkexec nemo`）因没有认证代理而无法弹出密码框或直接失败。装 `systemd-pam` 后重启 lightdm/重登即恢复（`~/.xsession-errors` 出现 `Cinnamon registered as the Polkit agent for the active session (N)`）。2027-01-01 从 `Fedora ... cinnamon` Live ISO 实测确认，已补进本文档与 `test/test-cinnamon-build.sh`。
- 显示管理器不会自动被拉进来：CI 里第一次就因为没装 `lightdm` 直接进文本控制台，后来显式 `dnf -y install lightdm`。
- 当前 `test/test-cinnamon-build.sh` 的做法值得沿用：
  - 从参考 `cinnamon*.desktop` 的 Exec 命令反查 RPM（`dnf -q provides "*/$cmd"`）；
  - **只按包名安装，不传 NEVRA**：`dnf provides` 可能从不同仓库返回不同版本（如 updates 的 6.8.4 与 fedora 的 `6.7.9^unstable`），传 NEVRA 会让 dnf 拒绝事务；
  - 保留弱依赖；`dnf -y update` 放在最后，保证内核/模块与 `make iso` 重建 initrd 时一致；
  - 自动登录额外加 `autologin-session=cinnamon`，否则多桌面共存时可能进错会话。
- 虚拟机显卡异常时选 `cinnamon2d`（软件渲染）会话排查；Wayland 会话仍属实验性。

---

## H. RPM 缓存与清理

- `KEEP_DOWNLOADED_RPMS` 默认 `1`（`args.sh`），`DNF_CACHE_DIR="$SCRIPT_DIR/dnf-cache"`。这是缓存总闸，改成 0 会失去断点续建能力。
- 三层保护，顺序不能反：
  1. `restore_rpm_cache()`：新 root 引导前把缓存里的 `.rpm` 用 `cp -a -n` 复制进 `root/var/cache/dnf`；
  2. `mount_rpm_cache()`：mod 阶段把宿主 `dnf-cache` bind mount 进 chroot，下载直达宿主；打包前 `umount_rpm_cache()`；
  3. `preserve_rpm_cache()`：`cleanup_live_image()` 第一步先把 rootfs 内残余 RPM 备份回宿主，再删日志 / `/tmp` / history / SSH host key / `resolv.conf` / `localtime`。
- `clean_all.sh` 也会**先卸载 bind mount 再 `rm -rf new_building_os`**，否则会顺着挂载把宿主缓存删掉；备份同样用 `cp -a -n`。
- `make clean` 删除 `new_building_os/`、`image/`、`fsimg/`、`lorax-templates/`、根目录 `*.iso`，但保留 `dnf-cache/`。
- 多机共享缓存时可以整个 `dnf-cache/` 拷贝；`-n` 保证不覆盖已有文件。

---

## I. GitHub Actions

### I1. 四个 workflow 与共同点

- 四个 workflow：`build-iso.yml`（基础 ISO）、`test-xfce.yml`、`test-cinnamon.yml`、`release-iso.yml`（手动发版，见 I2）。**四个都只支持手动 `workflow_dispatch`，没有任何 `push` / `pull_request` 自动触发**——改动推送后不会自动跑构建，需要到 Actions 页手动点 "Run workflow"。测试/build 都在 `ubuntu-latest` 上用 `docker run --privileged` 启动 `fedora:<version>` 容器，因为 chroot 挂载和 livemedia-creator 需要 `CAP_SYS_ADMIN`。
- 容器内创建普通用户 `builder`（免密 sudo），把整个工作区挂到 `/workspace`，`chown -R builder:builder`，再 `su -p builder -c 'bash test/test-*.sh'`（或 `make bootstrap && make`）。
- 环境变量通过 `docker run -e` 传入（`TARGET_*`、`SQUASHFS_COMPRESSION`、`CI=1`、`ALLOW_CROSS_VERSION_BUILD=1`、`ENABLE_SSH`），见 D4 的传参限制。四个 workflow 都在 `workflow_dispatch` 提供 `enable_ssh` 布尔输入（默认 `false` 关闭），映射为 `ENABLE_SSH` 后经 `docker run -e` 传进容器；设为 `true` 则产出的 ISO 开启 SSH、root/root。
- 成功判定靠 rootfs 里的标记文件，**必须写在 `/var/tmp`**（测试用 `/var/tmp/.xfce-iso-test-marker`、`.cinnamon-iso-test-marker`）：`/root` 是 `0700 root:root`，普通用户 `builder` 在宿主机无法 stat。
- **上传策略不同，别照抄**：`test-xfce.yml` / `test-cinnamon.yml` 用 `if: always()` + `if-no-files-found: warn`，失败时也要能拿到日志和部分产物；`build-iso.yml` 用 `if-no-files-found: error` 且没有 `if: always()`，产物缺失即失败、失败时不上传，排查只能看步骤日志。所有 Actions artifact 产物都只保留 1 天。
- 旧版本的 `build-iso.yml` / `test-xfce.yml` / `test-cinnamon.yml` 曾在 `push` / `pull_request` 时按 `paths` 自动触发（改 `build.sh`、`mods/**`、对应测试文档就会跑 CI），现已全部移除，只保留手动触发；不要按旧描述以为推送会触发构建。
- CI 生成的 ISO 与本机构建不同（名字/版本由 env 覆盖），验证时别拿旧产物当新结果。

### I2. 发版工作流 release-iso.yml

这个 workflow 是 2026-12-10 新增的，容易漏看：

- **只支持手动触发** `workflow_dispatch`，三个输入：`fedora_version`（默认 45）、`compression`（`xz` / `zstd` / `gzip`，默认 xz）、`release_tag`（留空则自动生成 `fedora-minimal-<版本>-ci-<run>`）。不会在 push 时跑，避免刷屏 Releases 页面。
- 目的是把 ISO 作为 **GitHub Release asset** 发布，绕开 Actions artifact 存储配额。`permissions: contents: write`，用仓库自带的 `secrets.GITHUB_TOKEN` 即可；**不需要个人 token**，更不要把 token 写进任何文件。
- **单个 Release asset 必须小于 2 GiB**：发布前有 `stat` guard，达到或超过 `2147483648` 字节直接 `::error::` 退出。超限时先排查 rootfs 里是否装入了非必要的大包，再比较不同压缩选项的产物大小；不要删掉这个检查。
- 同 tag 重跑用 `gh release upload ... --clobber` 覆盖旧 asset，不会因 tag 已存在而失败；tag 不存在时 `gh release create` 自动创建。
- `concurrency` 组是 `fedora-mini-release-${{ github.ref }}`、`cancel-in-progress: false`：**上传中途不要取消运行**，否则会留下半截 Release。
- **构建路径与测试 workflow 不同**：release 容器里只装 `sudo util-linux make`，随后执行 `make bootstrap && make`（bootstrap 自动装全依赖）；测试 workflow 手工装完整依赖清单、跑 `make chroot` + `make iso`，不走 bootstrap。改依赖时要同时检查两条路径。
- RPM 缓存 key 基于 `args.sh`、`minimal.ks`、`mods/**/install.sh`、`mods/install_all_mods.sh` 的 hash；改这些文件会换缓存 key。
- Release asset 没有 artifact 的 1 天保留期，删除 Release/tag 才会消失；验证发版产物要用 `gh release view <tag>` 拿到的 URL，不要用 Actions 产物链接。

---

## J. 与 Ubuntu-Mini 的关键差异

两个项目同源于 AnduinOS-2，但启动栈完全不同。**不要跨项目照搬脚本或术语**：

| 维度 | Ubuntu-Mini | fedora-Mini |
|---|---|---|
| Live 启动 | casper + `boot=casper` | dracut + `dmsquash-live` + `root=live:CDLABEL=FEDORA_LIVE` |
| initrd 重建点 | `make iso` 重建 casper initrd | `make iso` 从最终 rootfs 重建 dracut initrd |
| 包缓存 | `/apt-cache` + `KEEP_DOWNLOADED_DEBS` | `dnf-cache/` + `KEEP_DOWNLOADED_RPMS` |
| 账号 | 按该项目的 casper/livesys 机制 | `liveuser` 由自写的 systemd service 开机创建 |
| 桌面安装 | apt 体系，可能触发 casper/dracut 冲突 | dnf 组/包；XFCE 要补齐弱依赖，肉桂要显式装 lightdm |
| 引导修复 | 检查 `scripts/casper`、拒绝 dracut 文件 | 模板去 `rd.live.check`、自愈 `gcd*.efi` 与 `/boot/vmlinuz` |

`iso-scan/filename` 是 Ubuntu loopback 场景的参数，本项目里**不要加**。

---

## K. CI 历史失败日志速查

下表是本机/工作流实际出现过的报错原文（或关键片段）。**当前代码已修复**；若在日志里再次看到，先确认跑的是不是旧代码或旧 ISO，再按对应章节排查，不要从头重新推导。

| 报错原文 / 关键片段 | 实际根因 | 已固化对策 | 详情 |
|---|---|---|---|
| `Complete!` 后出现 `[FAILED] XFCE installation did not complete. Check the dnf output above.` | dnf 248 个包其实全部装完；成功标记写在 chroot 内 `/root/.xfce-iso-test-marker`，`/root` 是 `0700 root:root`，宿主机普通用户 `builder` 无法 stat | 标记改到 `/var/tmp/.xfce-iso-test-marker`；上传步骤加 `if: always()` 和 `if-no-files-found: warn` | [I](#i-github-actions) |
| `sudo: mkfs.ext4: command not found` → `make: *** [makefile:109: iso] Error 1` | `make iso` 不跑 `bootstrap`，CI 容器只装了 `sudo util-linux make`，缺 `e2fsprogs`（以及后续 lorax/xorriso 等） | CI 容器按 `makefile` 的 `DEPS` 补齐全部宿主依赖 | [D1](#d1-bootstrap-只在-make-里跑) |
| 启动时 `Media check failed! We do not recommend using this medium` | Lorax 模板 `set default="1"` + `rd.live.check`；hybrid ISO 在 VirtualBox 里误校验 | 复制模板，默认项改 0，全模板树删除 `rd.live.check`，构建前断言 | [E1](#e1-默认启动项触发-media-check-failed) |
| `dracut[E]: No '/dev/log' or 'logger' included for syslog logging` | 最小化 initrd 里没有 syslog 接收端 | **无害告警，不是失败原因**；不要为此改 initrd 或把 `quiet` 加回内核行 | [E2](#e2-去掉-quiet-后的-audit-刷屏) |
| 启动到 `network-online.target` 后长时间无登录提示 | `dnf --installroot` 不应用 presets，`getty@tty1.service` 没启用 | mod 85 启用 `getty@tty1.service` 和 `serial-getty@ttyS0.service`；临时排查用 `systemd.unit=rescue.target` | [F3](#f3-到达-graphicaltarget-但没有任何登录提示假死) |
| `fedora-base-login:` 提示被 `unit=... res=success` 刷屏 | 没有 auditd，内核 audit 事件回落到 printk；之前 `quiet` 掩盖了它 | 内核行追加 `audit=0 loglevel=4`，保留 systemd 状态 | [E2](#e2-去掉-quiet-后的-audit-刷屏) |
| 有账号仍 `Login incorrect` | authselect 的 `system-auth` 是 `%ghost`，`dnf --installroot` 不生成；kickstart `authselect` 在 `--fs-image` 不执行 | mod 03 执行 `authselect select` 或回退手写 PAM，并强制 `pam_unix.so nullok` | [F2](#f2-登录失败-login-incorrect-即使密码对) |
| XFCE 登录后 `Unable to contact settings server: Failed to execute child process "dbus-launch"` | `dbus-x11` 未装；`install_weak_deps=False` 不拉弱依赖 | 显式装 `dbus-x11 dbus-daemon dbus-tools` 并 `--global enable` 用户单元 | [G1](#g1-xfce最小化组会漏掉关键组件) |
| 登录后弹 `XFCE PolicyKit Agent` 错误框 | 缺 `polkitd`，agent 注册失败 | 显式装 `polkit` + `xfce-polkit`，`systemctl enable polkit.service` | [G1](#g1-xfce最小化组会漏掉关键组件) |
| 登录后弹**空白** `XFCE PolicyKit Agent` 错误框 | 缺 `systemd-pam`（`pam_systemd.so`），登录会话未注册到 `systemd-logind`，agent 取不到 subject | 显式装 `systemd-pam` | [G1](#g1-xfce最小化组会漏掉关键组件) |
| 肉桂 ISO 启动后直接进文本控制台 | `lightdm` 没被当作依赖拉进来 | 显式 `dnf -y install lightdm`，并用 `autologin-session=cinnamon` | [G2](#g2-肉桂-cinnamon) |
| 肉桂进桌面但窗口没标题栏 / 报 `Cri-3.0.typelib` 缺失 | 只装 `cinnamon`，缺 `muffin`/`cinnamon-session`/`cjs` 等核心包 | 显式列最小集合或走完整环境组；必要时 `dnf -y update` | [G2](#g2-肉桂-cinnamon) |
| 肉桂 Nemo 右键「以 root 打开」没反应 / `No authentication agent found` | 缺 `systemd-pam`（`pam_systemd.so`），logind 无会话，`Failed to register Polkit Agent` | 显式装 `systemd-pam` 后重启 lightdm/重登；`loginctl list-sessions` 应出现会话 | [G2](#g2-肉桂-cinnamon) |
| `dnf provides` 返回不同仓库的 NEVRA 导致事务被拒 | updates 与 fedora 仓库版本不一致（如 `6.8.4` vs `6.7.9^unstable`） | 只传包名给 `dnf install`，不传 NEVRA | [G2](#g2-肉桂-cinnamon) |
| lmc 报 `No kernels found, cannot rebuild_initrds` | `dnf --installroot` 不跑 `kernel-install` `%post`，没有 `/boot/vmlinuz-*` | 从 `/lib/modules/<kver>/vmlinuz` 复制出 lorax 要的文件名 | [D4](#d4-initrd-与-efi-自愈不要优化掉) |
| lmc 找不到 `EFI/BOOT` / `gcdx64.efi` | 签名加载器在独立 `grub2-efi-*-cdboot` 子包，`--installroot` 不会自动拉入 | mod 01 显式装；`ensure_live_gcd_efi()` 从官方包恢复，禁止用 `grub2-mkimage` 重建 | [D4](#d4-initrd-与-efi-自愈不要优化掉) |
| `cannot open .../i386-pc/moddep.lst` | rootfs 缺 `grub2-pc`（→ `grub2-pc-modules`），lorax 从 rootfs 拷 BIOS 模块时失败 | mod 01 按 `TARGET_ARCH` 装对应引导包 | [D5](#d5-早期-rootfs-引导的三个包名--路径坑12-09-白天修复) |
| 装 `iproute2` 报找不到包 / dnf key 找不到 | Fedora 包名是 `iproute`；GPG key 已迁到 `/usr/share/distribution-gpg-keys` | 用 `iproute`；装 `distribution-gpg-keys` 并建 `/etc/pki/rpm-gpg` 兼容软链 | [D5](#d5-早期-rootfs-引导的三个包名--路径坑12-09-白天修复) |

---

## L. 本机开发踩坑补充（Windows 宿主）

> 本章由**本机 2026-12-03～12-11 的开发日志**补充。A～K 由另一台机器在 12-13 整理，已覆盖绝大多数构建/CI 坑；这里只收录本机特有、正文尚未成段记录的部分。
> 脱敏约定：下文出现的 Windows / 虚拟机路径（如 `D:\GitHub\...`、`/mnt/D`）均为**假设示例，假设你的路径为所写值**，请按自己的实际路径替换。
> 本章代码状态：下文涉及的修复均已提交推送。文档开头标注的是 A～K 作者写文档时的状态，之后本仓库又有若干文档与上传提交，不必按旧状态回退。

### L0. 本机最大的限制：没有 Fedora 构建机

假设开发环境是 **Windows + Git Bash**，假设你的路径为 `D:\GitHub\fedora-Mini`（示例，请按实际替换）。这里跑不了 `dnf`、`build.sh`、`livemedia-creator`、chroot mount，`make` 根本无法执行。因此：

- 本机 AI 能做的验证只有静态项：`bash -n`、把内嵌 heredoc 提取出来单独 `bash -n`、YAML 解析、stub 测试、静态 call-tree 检查。
- **实际构建与启动验证由用户在 Fedora 机器或 GitHub Actions 上完成**。不要声称"已验证构建成功"；验证到哪一步就如实说到哪一步。
- 用户明确说过"跳过测试，我自己来测试"：不要擅自跑 `make`，本机也跑不起来。

### L1. Cubic 定制工作流与 `/etc/skel` 的认知转变

用户的主工作流之一是**用 fork `cubic_fedora` 直接在生成好的 ISO 上定制**，而不是纯 `make chroot`。这条路线上踩过的坑：

- **旧模型**（引入 `liveuser` 开机创建机制之前，用户 `fedora` 在构建时由 `useradd -m` 创建）：`/etc/skel` 只在 `useradd -m` 那一刻复制**一次**。之后往 skel 放文件、或删除家目录再重建，`/home/fedora` 都不会重新填充——Ubuntu/casper 每次开机重建 live 用户才有"skel 每次生效"的效果。当时正确做法是**直接把 dotfiles / `.config` 拷进 `/home/fedora` 并 `chown fedora:fedora`**。
- **新模型**（引入 `liveuser` 开机创建机制之后，`liveuser` 开机由 `create-live-user.service` 创建）：家目录每次开机从 `/etc/skel` 现造，所以现在往 skel 放定制文件**会生效**。不要用旧模型的"skel 无效"经验去判断新镜像。
- 判断镜像属于哪种模型：在 Cubic chroot 里 `id liveuser`——**能查到**是旧镜像（构建时建账号、**skel 无效**）；**查不到**是新镜像（开机建账号、**skel 生效**）。
- 图形设置的两个老坑仍然成立：`~/.config/dconf/user` 是**二进制 GVariant 库**，整文件拷贝属主不对时会被忽略，可靠做法是源机 `dconf dump / > cfg.ini`、目标 `dconf load / < cfg.ini`；SELinux enforcing 时拷进去的文件可能读不到，需要 `restorecon -RF /home/<user> /etc/skel`。

### L2. 三类 `bash -n` 抓不到、只在运行时炸的坑

1. **函数名拼写不一致**：`build.sh` 定义的是 `unmount_live_root`，但三处调用写成了 `umount_live_root`，一路跑到打包阶段才报 `umount_live_root: command not found`。`bash -n` 不检查"未定义函数"，改完函数名必须全仓 `grep` 调用点核对。
2. **内嵌 heredoc 的反斜杠转义**：生成脚本用的 quoted heredoc 里，换行前多写了一个字面反斜杠（两个 `\\`），生成出来的脚本把 `\` 当成命令执行。外层 `bash -n build.sh` **只校验 heredoc 语法、不校验生成出的内容**，必须把 heredoc 抽出来单独 `bash -n`：

   ```bash
   sed -n '/^cat > \/usr\/local\/sbin\/create-live-user/,/^EOF$/p' \
     mods/03-live-account-mod/install.sh | sed '1d;$d' | bash -n
   ```

3. **`sudo chroot` 丢环境变量**：CI 里选了 Fedora 45，但 mod 里 `TARGET_FEDORA_VERSION` 报 43（`args.sh` 默认值），看起来像配置没生效。根因是 `sudo chroot` / `chroot` 不继承调用者的环境变量。对策是 `apply_mods()` 用 `/usr/bin/env VAR=...` 显式传入 `TARGET_FEDORA_VERSION` / `TARGET_NAME` / `TARGET_BUSINESS_NAME` / `TARGET_BUILD_VERSION`（正文 F4 记了传参限制，这里补的是根因）；别去改 `args.sh` 默认值。

### L3. `make iso` 后再进 chroot：先恢复 `resolv.conf`

`cleanup_live_image()` 会从 rootfs 删掉 `/etc/resolv.conf`（连同日志、`/tmp`、history、SSH host key、`localtime`）。所以 `make iso` 之后若再 `make chroot` 进去装包，**dnf 没有 DNS**。端到端测试脚本因此在 chroot 前显式把宿主 `resolv.conf` 拷回 rootfs；手工定制时同样要先恢复。正文 H 只记了"清理时会删"，这里补的是它对后续定制的影响。

### L4. EFI 引导文件的弯路：先自建 unsigned，后改用 `cdboot` 子包

排查 `EFI/BOOT` 缺失时，本机一开始想用 `grub2-mkimage` 自建一个**未签名**的 `gcdx64.efi`，方向错了。网页遇到 bot challenge，按规则停下，由用户手动提供 `grub2.spec.txt`、SRPM 和 src.fedoraproject.org 页面；从 SRPM 的 `grub.macros` 才确认：官方 `gcdx64.efi` 带 `--sbat` / `memdisk.squashfs` 并经 pesign 签名，打包在独立的 **`grub2-efi-x64-cdboot`** 子包里，不是 `grub2-efi-x64` 的依赖。教训：需要官方签名引导文件时**先查现成子包**，别自建——自建会丢签名、完整模块集和 SBAT，Secure Boot 过不了。正文 D4 记了最终对策，这里补的是"曾走的弯路 + bot challenge 时让用户手动贴资料"这段过程。

### L5. lorax 45 没有 `--squashfs_args`

早期按旧资料给 `livemedia-creator` 传 `--squashfs_args`，lmc 直接拒绝。lorax 45 的压缩只由 `--compression`（默认已是 `xz`）和 `--compress-arg` 控制。现在 `squashfs_args_if_supported()` 只检测并传 `--compression`，把 xz 显式化；`args.sh` 与 CI 默认值也统一为 xz。别再把 `--squashfs_args` 加回去。

### L6. 本机协作习惯（接手时容易忽略）

- **用户会直接手改文件**（README、`docs/cinnamon-customization.md`、`build-iso.yml` 的 `retention-days` 等）。改动前先读当前内容、保留手动编辑，**不要整文件覆盖**；曾出现手改的 `rpm -e --nodeps` 步骤被覆盖的风险，已刻意保留。
- README 已拆成根 `README.md`（纯英文）+ `docs/README.zh-CN.md`（中文）。同步手改要**双向更新**，并检查中文文档里 `LICENSE` 的相对路径 `../LICENSE`（文件移进了 `docs/`）。
- 本机多次出现"改动未提交/未推送"状态；接手时以 `git status` 为准，别假设已推送。
- 网络实况：`github.com` 可达，但 `raw.githubusercontent.com` / `jsdelivr` 被阻。按硬性规则第 2 条，**停下把原样 URL 发给用户手动打开并贴回内容**，不要用猜测或擅自换源替代。

---

## 交接检查清单

在新机器上接手时按顺序确认：

1. `git status --short` 干净；`git rev-list --left-right --count HEAD...origin/main` 为 `0 0`。
2. 有权限位噪音先 `make fix-perms`，确认无真实内容改动再 `git checkout -- .`。
3. 确认 `args.sh`：`TARGET_FEDORA_VERSION` 与需求一致；`KEEP_DOWNLOADED_RPMS=1`；需要 mod 看到的自定义配置写进文件而不是只 export。
4. 确认宿主是 Fedora、普通用户 + 免密 sudo；先跑 `make bootstrap`。
5. 确认 `makefile` 有 `chroot`、`iso` 目标；`make chroot`/`make iso` **不**依赖 bootstrap，依赖要手动齐。
6. 确认 `build.sh` 中保留：`prepare_lorax_templates()` 的全模板树清理与断言、`rebuild_dracut_initrd_from_rootfs()`、`ensure_live_gcd_efi()`、`has_live_module()` 的完整输出抓取、`preserve_rpm_cache()` 在清理之前、`--resultdir` 预删除。
7. 确认 `mods/03-live-account-mod/install.sh` 仍生成 PAM 栈和 `nullok`、开机创建 `liveuser`、不再有构建时 `fedora` 账号。
8. 确认 `mods/04-ssh-mod/install.sh` 按 `ENABLE_SSH` 决定 sshd 与 root 密码（默认关闭），`mods/85-cleanup-mod/install.sh` 启用 getty 且不再无条件禁用 sshd。
9. 定制 rootfs 后一定执行 `make iso`；只跑 `make chroot` 不会更新 ISO。
10. 提交前避开 `new_building_os/`、`image/`、`fsimg/`、`dist/`、`lmc-result/`、`lorax-templates/`、`dnf-cache/`、`.workbuddy/`（没有 `.gitignore`，全靠人工检查）。
11. 改动涉及桌面/CI 时，提交推送后重跑对应 workflow；本地验证要启动新 ISO，不要复用旧产物。改宿主依赖时同时检查测试 workflow（手工装依赖）与 `release-iso.yml`（走 `make bootstrap`）两条路径。
12. 需要发版时手动触发 `release-iso.yml`：确认 ISO 小于 2 GiB、`release_tag` 正确；同 tag 重跑会 `--clobber` 覆盖，上传中途不要取消。

---

## 附：关键命令速查

```bash
# 同步
git status --short
git fetch origin
git rev-list --left-right --count HEAD...origin/main
git pull --ff-only origin main

# 构建
make bootstrap        # 宿主 Fedora 检查 + 安装依赖（只 make 会自动跑）
make customize        # TUI 设置名称/版本/Fedora 版本/仓库
make menuconfig       # TUI 细粒度编辑 args.sh
make                  # 从头构建 rootfs + ISO
make chroot           # 进 rootfs 定制；缺 rootfs 时先构建但不产 ISO
make iso              # 从最终 rootfs 重建 initrd 并打包（改完必做）
make clean            # 清理产物但保留 dnf-cache
make fix-perms        # 恢复可执行位与 Unix 行尾

# 自检
grep -n 'KEEP_DOWNLOADED_RPMS\|TARGET_FEDORA_VERSION' args.sh
grep -n 'rd.live.check\|set default' build.sh
ls mods/*/install.sh
bash -n build.sh && bash -n test/test-xfce-build.sh && bash -n test/test-cinnamon-build.sh

# 验证 ISO 启动项（假设你的挂载路径为 /mnt，请按实际替换）
sudo mount -o loop dist/*.iso /mnt
grep -R 'rd.live.check\|set default' /mnt/boot/grub2/grub.cfg /mnt/EFI/BOOT/grub.cfg
```
