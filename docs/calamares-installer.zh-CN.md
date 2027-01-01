# 给 fedora-Mini ISO 打包 Calamares（GUI）安装器

> 目标：让 ISO 启动后像其它发行版一样在 GUI 里**分区、格式化、指定挂载点、输入用户名/密码**，然后把 ISO 里的 Live rootfs 装到目标硬盘，并应用这些设置。
> 配套实现位于仓库根目录 [`calamares/`](../calamares/)，参考 `arch-mini` 的同名实现，采用**路线甲：解包 Live rootfs，完整保留桌面/中文等定制**。
> 与 Anaconda 相比，它走 KPMCore + parted，不依赖导致 `Anaconda.Modules.Storage` 失败的 D-Bus 存储栈，且装完能自动卸载安装器本体。

---

## 1. 这套实现包含什么

```
calamares/
├── settings.conf                       # 主配置：模块序列 + 两个 shellprocess 实例
├── modules/
│   ├── welcome.conf                    # 欢迎页分区指引（推荐擦盘、ESP 挂载点、BIOS/GPT 说明）
│   ├── partition.conf                  # 手动分区 + 可选“擦盘”向导（GPT + hybrid BIOS/EFI 布局）
│   ├── users.conf                      # GUI 创建的用户进 wheel(sudo) 组
│   ├── locale.conf                     # locale generations
│   ├── shellprocess-before.conf        # Live 环境准备脚本（dontChroot: true）
│   └── shellprocess-final.conf         # 目标系统收尾脚本（chroot 内）
├── branding/fedora-mini/               # 品牌文案与 icon.svg
├── scripts/
│   ├── calamares-before                # 解 /LiveOS/squashfs.img 并同步 rootfs 到 ${ROOT}
│   └── calamares-final                 # dracut、GRUB2、安全加固、卸载安装器
└── install.sh                          # 把上面这些装进 rootfs 的一次性工具
```

**GUI 页面 → 背后动作**：

| GUI 页面 | 作用 |
| --- | --- |
| 欢迎 / 语言 / 键盘 | Calamares 内置模块，应用所选 locale |
| 分区 | 手动创建/格式化分区、指定挂载点（`/`、`/boot/efi`）；也提供“擦盘”向导 |
| 用户 | 输入用户名 + 密码，加入 `wheel` 组获得 sudo |
| 安装（后台） | `calamares-before` 解出 `/LiveOS/squashfs.img` 内的 ext4 rootfs 并 `rsync` 到目标 → `calamares-final` 改造成磁盘系统 |

### 最关键的路径差异：Fedora 是 `/LiveOS/squashfs.img`（内层有嵌套 / 扁平两种）

`arch-mini` 的 squashfs 是单层 `<ISO>/arch/x86_64/airootfs.sfs`；而 Fedora Live 的外层镜像路径**固定**为 `/LiveOS/squashfs.img`。至于它的内部，存在两种都受 dracut `dmsquash-live` 支持的合法布局：

```
A) 嵌套（livemedia-creator --make-iso --fs-image fsimg/rootfs.img 直接产出）
<ISO>/LiveOS/squashfs.img
    └── LiveOS/rootfs.img     ← 内层 ext4 镜像（mkfs.ext4 -L live-rootfs）

B) 扁平（Cubic 打开后重新保存 / 手工 mksquashfs 重打包的 ISO）
<ISO>/LiveOS/squashfs.img     ← 本身就是根文件系统，根目录直接是 etc/、usr/ …
```

`calamares-before` **两种都支持**，所以无需关心 ISO 是哪条链路产出。Calamares 的 `unpackfs` 模块无法直接解开 A 的嵌套镜像，因此本实现**不用 `unpackfs`**，改由 `calamares-before` 在 Live 系统里：

1. 从 `/run/initramfs/live/LiveOS/squashfs.img`（或 udisks2 自动挂载的 `/run/media/liveuser/<LABEL>/LiveOS/squashfs.img`）定位外层镜像；
2. `mount -t squashfs -o loop,ro` 挂上（失败时降级 `unsquashfs`）；
3. 若找到 `LiveOS/rootfs.img`（或 `live-rootfs.img` / `ext3fs.img`），再 `mount -o loop,ro` 挂上内层 ext4（保留硬链接、xattr 与 SELinux 标签）；否则若挂载点根目录已有 `etc/os-release`，直接把它当作 rootfs；两者都不满足时打印目录清单并报错；
4. `rsync -aHAX --numeric-ids --one-file-system --exclude='/boot/efi'` 同步到 Calamares 传入的 `${ROOT}`。

`calamares-final` 在目标系统 chroot 内做的收尾：

1. 按 `/lib/modules/<kver>` 推导真实内核版本（**不用 `uname -r`**，chroot 内它是宿主内核）；
2. 从 `/etc/dracut.conf.d/*.conf` 移除 `dmsquash-live` 模块，**保留** `hostonly="no"` 与 Hyper-V/VMware/KVM/Xen 的 `add_drivers` 白名单，再用 `dracut -f` 重建 initramfs，并用 `lsinitrd -m` 校验不含 `dmsquash-live`；
3. 清 `/etc/default/grub` 的 Live 参数，`grub2-mkconfig -o /boot/grub2/grub.cfg`；UEFI 用 `grub2-install --target=x86_64-efi|aarch64-efi --removable --force`（生成 `EFI/BOOT/BOOTX64.EFI` 或 `BOOTAA64.EFI`，并补 EFI 侧 `grub.cfg`；`--force` 是因为 Fedora 的 `grub2-install` 默认拒绝写未签名 EFI 二进制，目标机需关闭 Secure Boot），BIOS/Legacy 走 `i386-pc`，GPT 盘缺 `bios_grub` 时用 `parted` 在首分区前空闲区自动补建；
4. `passwd -l root`，用 `sed -i --follow-symlinks` 移除 authselect 生成栈里的 `nullok`，`PermitRootLogin prohibit-password`；若构建 ISO 时开启过 `ENABLE_SSH=1`（root/root 且 sshd enabled），这一步是必须的收尾，避免公开默认密码进入装出的磁盘系统；
5. 停并禁用 `create-live-user.service`，删 `/etc/sudoers.d/10-liveuser-live` 与 `50-autologin.conf`；显式写 `/etc/sudoers.d/10-wheel`（`visudo -cf` 校验）并为 GUI 用户补 `wheel`；按原 `autologin-session` 重建指向新用户的自动登录；
6. 确保 `NetworkManager.service` enabled，校验 `/etc/fstab` 非空；
7. `dnf -y remove calamares kpmcore`（不 autoremove，保留共享库与文件系统工具），删 `/etc/calamares`、`/usr/local/bin/calamares-*` 与 `calamares.desktop`。

---

## 2. 前置条件

1. 已有一个可用的 `new_building_os/` rootfs（Fedora 构建宿主，已完成 `make chroot` 或 `make`）。
2. rootfs 里有 `grub2-tools`、`dracut`（`mods/01-install-fedora-base-mod` 已装）。
3. 目标 ISO 有图形桌面（XFCE / Cinnamon 均可；本方案在 XFCE/Cinnamon 的设计思路上移植，需保证 `calamares` 能启动）。
4. 构建机可联网执行一次 `dnf -y install calamares kpmcore dosfstools e2fsprogs xfsprogs btrfs-progs parted rsync squashfs-tools`（由 `install.sh` 自动完成，之后固化进 ISO）。`dosfstools` 等是 `kpmcore` 的可选依赖，缺了 KPMCore 会在手动分区界面隐藏 `fat32`，导致无法创建 EFI 分区；`parted` 供 BIOS+GPT 补建 `bios_grub` 使用。

> Fedora 45 官方源已核实存在 `calamares` 3.3.14（Qt6）与 `kpmcore` 26.08.3。

---

## 3. 打包步骤：把安装器装进 chroot 再打 ISO

> 关键顺序：**先 `make chroot` → 安装 Calamares → 退出 chroot → `make iso`**。
> ISO 是 rootfs 的快照，不能在 `make iso` 之后才装。

以下假设你的工程目录为 `/mnt/D/fedora-Mini/`（请按实际路径替换）。

### 3.1 把 bundle 放进 rootfs（进入 chroot 之前，宿主机侧）

```bash
cd /mnt/D/fedora-Mini              # 假设你的路径为 /mnt/D/fedora-Mini，请按实际替换
ls calamares/settings.conf calamares/scripts/
sudo mkdir -p new_building_os/root/calamares-bundle
sudo cp -a calamares/. new_building_os/root/calamares-bundle/
```

> `build.sh --chroot` 只复制 `mods/`，不会自动带 `calamares/`，所以要手动拷进 `new_building_os/root/`。

### 3.2 进入 chroot 安装

```bash
make chroot
```

在 **chroot 内**执行：

```bash
bash /root/calamares-bundle/install.sh

# 确认安装成功（含 FAT32/EFI 所需的 dosfstools、BIOS+GPT 所需的 parted、解包所需的 rsync/unsquashfs）
rpm -q calamares kpmcore dosfstools e2fsprogs xfsprogs btrfs-progs parted rsync squashfs-tools
command -v mkfs.fat parted rsync unsquashfs grub2-install grub2-mkconfig dracut
ls -l /etc/calamares/settings.conf /etc/calamares/branding/fedora-mini/branding.desc
ls -l /usr/local/bin/calamares-before /usr/local/bin/calamares-final
grep -E '^(Name|Exec)=' /usr/share/applications/calamares.desktop

exit    # 退出 chroot
```

`install.sh` 无参数时通过 `/proc/1/root` 与 `/` 的 inode 差异判断处于 chroot，并做四件事：

- `dnf -y install` 上述包清单，逐项校验 `mkfs.fat`、`parted`、`rsync`、`unsquashfs`、`grub2-install`、`grub2-mkconfig`、`dracut` 存在；
- 复制 `settings.conf`、`modules/`、`branding/fedora-mini/` 到 `/etc/calamares/`（不把 `install.sh` 本身带进去）；
- 复制 `calamares-before`、`calamares-final` 到 `/usr/local/bin/` 并设 0755；
- 写入 `/usr/local/bin/fedora-mini-install` 提权包装并覆写 `/usr/share/applications/calamares.desktop` 为 **Install Linux**（显式不带 `NoDisplay=true`），桌面菜单里只保留**一个**安装器入口。包装脚本用 `sudo /usr/bin/env ... /usr/bin/calamares` 透传 `DISPLAY` / `XAUTHORITY` / `XDG_RUNTIME_DIR` / `DBUS_SESSION_BUS_ADDRESS` 等会话变量，不依赖 polkit。

### 3.3 打 ISO

```bash
make iso
```

产物在 `dist/` 下，文件名包含 `$TARGET_ARCH`。

### 3.4 非交互 one-shot（跳过交互 chroot）

直接挂载 rootfs 后调用 `install.sh` 的宿主机模式：

```bash
cd /mnt/D/fedora-Mini              # 假设你的路径为 /mnt/D/fedora-Mini，请按实际替换
sudo bash calamares/install.sh new_building_os
sudo bash ./build.sh --iso
```

> 宿主机模式用 `chroot ... dnf -y install`，需 rootfs 的 `/dev`、`/proc`、`/sys` 已挂载且仓库可用；若报挂载点缺失，先按 `build.sh --chroot` 的挂载逻辑 bind mount 后再调用。

---

## 4. 使用 ISO 安装到磁盘（用户视角）

1. 用 ISO 启动，进入桌面（`liveuser` 自动登录）。
2. 打开桌面的 **Install Linux** 启动器（或终端 `sudo /usr/local/bin/fedora-mini-install`；不要再用 `pkexec`，极简 Live 里 polkit 授权常常失效）。
3. 依次填写：语言 → 键盘 → 分区 → 用户（用户名/密码）→ 摘要。
   - **分区**：至少给 `/`；UEFI 还需 FAT32 分区挂载 `/boot/efi`（512M 足够），也可直接挂到 `/boot`（建议 ≥1G）。“擦盘”向导使用 GPT + hybrid BIOS/EFI 布局，自动含 `bios_grub` 与 EFI 分区。BIOS/Legacy 手动分区若用 GPT，需另建 1~2MiB 无文件系统分区并设 `bios_grub` 标志（或选 MBR/msdos 分区表）。
   - 若在文件系统下拉里看不到 `fat32`（只剩 ext4/swap 等），是 rootfs 缺 `dosfstools`：KPMCore 按 `mkfs.*` 是否存在过滤列表，重跑 `install.sh` 或 `dnf -y install dosfstools` 后重启 Calamares。
4. 点“安装”，Calamares 会解出 `/LiveOS/squashfs.img` 里的 rootfs 并在目标系统内执行收尾脚本。
5. 完成后重启、拔掉 ISO，应从磁盘进入图形登录界面，用第 3 步创建的用户登录。

---

## 5. 验证清单

打包后在 rootfs 内检查：

```bash
rpm -q calamares kpmcore dosfstools rsync squashfs-tools
command -v mkfs.fat parted rsync unsquashfs
ls -l /etc/calamares/settings.conf /etc/calamares/modules/shellprocess-before.conf
ls -l /etc/calamares/branding/fedora-mini/branding.desc /etc/calamares/branding/fedora-mini/icon.svg
ls -l /usr/local/bin/calamares-before /usr/local/bin/calamares-final
grep -c 'shellprocess@final' /etc/calamares/settings.conf   # 应为 2：instances + exec
```

安装到磁盘后在目标系统内检查：

```bash
grep -R add_dracutmodules /etc/dracut.conf /etc/dracut.conf.d/   # 不应含 dmsquash-live
lsinitrd -m /boot/initramfs-*.img | grep -x dmsquash-live        # 应无输出
ls /boot/efi/EFI/BOOT/BOOTX64.EFI /boot/efi/EFI/BOOT/grub.cfg    # aarch64 为 BOOTAA64.EFI
passwd -S root | awk '{print $2}'                                # 应为 L（锁定）
systemctl is-enabled NetworkManager.service                      # enabled
systemctl is-enabled create-live-user.service                    # disabled
cat /etc/fstab                                                   # 非空，按 UUID
cat /etc/sudoers.d/10-wheel                                      # %wheel ALL=(ALL:ALL) ALL
whoami                                                           # GUI 创建的用户
```

---

## 6. 已知边界与待验证

- **真实装盘全流程仍在实测**：已按 Fedora 的 ISO 布局、dracut、GRUB2、authselect、dnf 逐项改写；GUI 分区与用户页已跑通，解包 → `calamares-final` 收尾 → 重启进磁盘仍需实测确认。
- **`/LiveOS/squashfs.img` 不要写错**：Fedora Live 的外层镜像固定在 ISO 根目录的 `/LiveOS/`，不是 arch-mini 的 `/arch/x86_64/airootfs.sfs`；`calamares-before` 会依次检查 `/run/initramfs/live` 与 udisks2 自动挂载点下是否存在 `/LiveOS/squashfs.img`。
- **Cubic 重打包后没有内层 `rootfs.img`**：`livemedia-creator` 直接产出嵌套结构，但 Cubic 打开 ISO 再保存时会把 rootfs 目录直接压成单层 `/LiveOS/squashfs.img`，因此旧版报 `no inner rootfs.img found inside .../LiveOS/squashfs.img`。现版 `calamares-before` 已兼容单层（检测根目录 `etc/os-release`）与嵌套两种布局。
- **装完启动报 `文件 "/.../boot/vmlinuz-..." 未找到` + `您需要先加载内核`**：Cubic / `kernel-install` 在构建 chroot 内生成的 BLS 条目 `/boot/loader/entries/*.conf` 把构建机路径前缀写进了 `linux`/`initrd`（例如 `linux /fedor/custom-root/boot/vmlinuz-...`，对应构建机 `/mnt/A3/fedor/custom-root`），装到硬盘后 GRUB 自然找不到。`calamares-final` 已新增 BLS 归一化：删掉指向不存在内核的旧条目、把 `linux`/`initrd` 统一成 `/boot/...`，并把 `options` 里的 `root=` 固定为 `/etc/fstab` 中 `/` 的 UUID。若要在 Cubic chroot 里立即修已打包的 rootfs，执行：

```bash
KVER="$(find /lib/modules -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort -V | tail -1)"
for f in /boot/loader/entries/*.conf; do
    kv="$(sed -n 's/^version[[:space:]]\+//p' "$f" | head -1)"
    [[ "$kv" == "$KVER" && -f "/boot/vmlinuz-$kv" ]] || { rm -f "$f"; continue; }
    sed -i -E -e 's|^(linux[[:space:]]+).*/boot/|\1/boot/|' \
              -e 's|^(initrd[[:space:]]+).*/boot/|\1/boot/|' "$f"
done
grep -H -E '^(linux|initrd|options)' /boot/loader/entries/*.conf
```
- **进度停在 83%「正在运行 shell 进程…」很久**：此时通常是 `shellprocess@final`（最后一步 `dnf -y remove` 或 `dracut`）。在 chroot 内 `dnf` 会尝试刷新远端仓库元数据，Live 网络受限时会挂几分钟；`grub2-mkconfig` 的 `os-prober` 扫描已挂载磁盘也可能拖慢。现版已改为 `dnf -y --disablerepo='*' remove calamares kpmcore`（纯 rpmdb 离线卸载 + 180s 超时）、`GRUB_DISABLE_OS_PROBER=true`，并给 `dracut` 加 600s 超时，卡住会明确报错而不是无限等待。若仍卡住，在安装 Live 会话的终端运行 `ps auxf | grep -E 'calamares|dnf|dracut|grub2'` 定位具体进程。
- **`grub2-install: This utility should not be used for EFI platforms ... invoke the --force option`**：Fedora 的 `grub2-install` 检测到 Secure Boot 平台状态时会拒绝写未签名 EFI 文件。已加 `--force`，与 Live ISO 使用未签名 `BOOTX64.EFI` 的事实一致；装好的系统需要在固件里关闭 Secure Boot 才能引导（若要支持 Secure Boot，需改用签名 shim + 签名 grub 的完整链路）。
- **桌面图标点不开、必须命令行 sudo 才能起 Calamares**：`pkexec` / `calamares_polkit` 在极简 Live 里常因缺少 polkit 认证 agent 或 `liveuser` 空密码而失败。现版 `install.sh` 改为写 `/usr/local/bin/fedora-mini-install`，通过 `sudo /usr/bin/env` 透传 X 会话变量启动；前提是 `/etc/sudoers.d/10-liveuser-live` 存在（由 `03-live-account-mod` 提供）。
- **`calamares-before` 绝不能停 `lightdm` / 显示管理器**：Calamares 由桌面启动器经 pkexec 拉起，停掉 DM 会让 systemd 连 Calamares 一起 SIGKILL，表现为点安装后黑屏、目标盘为空（详见 `arch-mini/docs/PITFALLS.zh-CN.md` G 节）。这里只停 `create-live-user.service`。
- **模块名随版本增删**：`settings.conf` 里的 `hwclock` / `localecfg` 等在不同 Calamares 版本可能改名或移除。若启动报 “module not found”，用 `calamares -d` 看 Modules 页，删掉缺失模块即可（不影响核心流程）。
- **品牌必填键**：`branding.desc` 的 `componentName` 必须与目录名、`settings.conf` 的 `branding:` 一致（均为 `fedora-mini`），且 `productIcon` / `productLogo` 必须指向非空 `icon.svg`，`slideshow` 必须存在（可为空列表），否则可能触发 Qt 断言崩溃。
- **PAM `nullok` 与 authselect**：Fedora 的 `/etc/pam.d/system-auth` 是 `/etc/authselect/system-auth` 的符号链接，`calamares-final` 用 `sed -i --follow-symlinks` 去除 `nullok`，不会把符号链接替换成普通文件。
- **Live 系统预览 GUI**：把 `calamares/` 放进系统后执行 `sudo bash install.sh --live`（跳过 chroot 守卫，直接装进当前 Live 系统，重启即失效）；正式打 ISO 仍按第 3 节装进 rootfs。

---

## 7. 相关文档

- [打包前 ISO 清理文档](iso-cleanup.zh-CN.md)
- [XFCE 桌面定制与 Anaconda 安装器](xfce-customization.md)
- [Cinnamon 桌面定制与 OEM 安装](cinnamon-customization.md)
- [踩坑记录](PITFALLS.zh-CN.md)
