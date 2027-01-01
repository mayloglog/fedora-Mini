# 肉桂（Cinnamon）桌面定制指南

本文记录在 `minimal.ks` + `dnf --installroot` 构建的 rootfs 上安装肉桂桌面的流程和注意事项，包含**完整环境组安装**和**最小化安装（从头测试）**两条路径，供基于 `make chroot` → 定制 → `make iso` 工作流的定制者参考。XFCE 最小化安装的踩坑见 `docs/xfce-customization.md`；CI 端到端实现见 `test/test-cinnamon-build.sh`（只显式安装肉桂 `.desktop` 条目对应的包，dnf 依赖允许安装）。

## 示例安装流程（进入 chroot 后直接粘贴运行）

前置条件：已执行 `make chroot` 生成 `new_building_os`，并在宿主机恢复 chroot 的 DNS：

```bash
sudo cp -L /etc/resolv.conf new_building_os/etc/resolv.conf
```

`liveuser` 账号**不在构建时创建**，而是由 `mods/03-live-account-mod` 安装的 `create-live-user.service` 在开机时创建（空密码、wheel/autologin 组免密 sudo），家目录每次开机从 `/etc/skel` 复制。因此 chroot / Cubic 里看不到它是正常的，详见 `docs/xfce-customization.md` 第 6 节。

进入 chroot 后，把下面整段粘贴执行：

```bash
set -e

# 1. 完整肉桂桌面环境（保留弱依赖，不要最小化）
dnf -y install @cinnamon-desktop-environment

# 显示管理器与 greeter（环境组通常会拉入，显式列出更稳妥）
dnf -y install lightdm slick-greeter slick-greeter-cinnamon xorg-x11-server-Xorg

# 让 LightDM 的 PAM 会话注册进 systemd-logind；缺它时 Cinnamon 的 polkit 认证代理注册失败，
# Nemo 右键「以 root 打开」（pkexec）会静默失败/报错，详见下方「修补：Nemo 以 root 打开失败」
dnf -y install systemd-pam

# 2. 启用 systemd 单元（--installroot 不应用 presets）
systemctl enable dbus.socket dbus-daemon.service polkit.service
systemctl enable --force lightdm.service
systemctl --global enable dbus.socket dbus-daemon.service

# 3. 中文语言包与默认 locale（不要禁用弱依赖）
dnf -y install langpacks-zh_CN
printf 'LANG=zh_CN.UTF-8\n' > /etc/locale.conf

# 4. LightDM 自动登录（依赖空密码的 liveuser 账号，开机时由服务创建）
mkdir -p /etc/lightdm/lightdm.conf.d
cat > /etc/lightdm/lightdm.conf.d/50-autologin.conf <<'EOF'
[Seat:*]
autologin-user=liveuser
autologin-user-timeout=0
autologin-session=cinnamon
EOF

# 5. 自检
cinnamon --version
test -f /usr/share/xsessions/cinnamon.desktop
command -v dbus-launch
test -s /etc/pam.d/system-auth
test -f /usr/lib64/security/pam_systemd.so   #缺它 polkit 认证代理无法注册，Nemo「以 root 打开」失效
```

退出 chroot 后在宿主机执行 `make iso`，生成的 ISO 即可直接进中文肉桂桌面。

> **修补：Nemo 右键「以 root 打开」无效（缺 `systemd-pam`）**。Cinnamon 内置的 polkit 认证代理（`/usr/share/cinnamon/js/ui/polkitAuthenticationAgent.js` 调用 Cinnamon 的 `PolkitAuthenticationAgent.register()`）要求会话已注册到 `systemd-logind`；`authselect` 的 `system-auth` 与 LightDM PAM 栈只通过 `-session optional pam_systemd.so` 引用该模块，而 `systemd-pam` 不会被环境组/弱依赖自动拉入。缺失时 `pam_systemd.so` 不存在，`loginctl list-sessions` 为空，会话日志出现：
> `cinnamon-session-binary: Could not get session id for session. Check that logind is properly installed and pam_systemd is getting used at login.`、`Failed to register Polkit Agent`；
> Nemo 右键「以 root 打开」通过 `pkexec nemo` 提权，此时没有认证代理，无法弹出密码框（报 `Error executing command as another user: No authentication agent found` 或无反应）。补装并重登即可：
>
> ```bash
> dnf -y install systemd-pam
> ls -l /usr/lib64/security/pam_systemd.so   #应存在
> ```
>
> 已运行的系统执行 `systemctl restart lightdm`（注销重登）后生效：`loginctl list-sessions` 应出现 `seat0`/`x11` 会话，`~/.xsession-errors` 出现 `Cinnamon registered as the Polkit agent for the active session (N)`，之后 Nemo 右键「以 root 打开」会正常弹出认证对话框。

## 最小化安装（从头测试）

只装 `cinnamon` 会进桌面但**窗口没有标题栏**，因为窗口装饰/会话相关的组件没到位。最小集合要把这些包显式列出来：

```bash
set -e

# 1. 最小可启动集合：cinnamon 本体之外，必须显式列出窗口装饰/会话相关包
dnf -y install cinnamon cinnamon-session cinnamon-settings-daemon \
               cinnamon-themes cinnamon-desktop cinnamon-menus muffin cjs \
               lightdm slick-greeter-cinnamon xorg-x11-server-Xorg \
               systemd-pam langpacks-zh_CN

# 2. 启用显示管理器并设默认 locale
systemctl enable lightdm.service
printf 'LANG=zh_CN.UTF-8\n' > /etc/locale.conf

# 3. 自检：命令或包缺一个都会导致进桌面但窗口没有标题栏
command -v cinnamon cinnamon-session muffin cjs lightdm Xorg
rpm -q cinnamon cinnamon-session cinnamon-themes cinnamon-desktop muffin cjs
test -f /usr/share/xsessions/cinnamon.desktop
test -f /usr/lib64/security/pam_systemd.so   #缺它 logind 无会话、polkit 代理注册失败、Nemo「以 root 打开」失效
```

标题栏（窗口装饰）由窗口管理器 `muffin` 绘制，会话由 `cinnamon-session` 拉起，主题来自 `cinnamon-themes`，JS 运行时是 `cjs`。这些虽然都是 `cinnamon` 的强依赖，但最小集合里不能指望被自动拉齐——显式列出来才稳妥。如果要自动登录桌面，把上一节的 `50-autologin.conf` 配置补上即可。退出 chroot 后仍需 `make iso` 重新生成镜像。

若运行时仍报 `Cri-3.0.typelib` 缺失：Fedora 45 的 `cinnamon` / `muffin` / `cjs` 包里都没有这个 typelib（它们提供的是 `Cinnamon-0.1`、`Clutter-0`、`Meta-0` 等），它通常是依赖残缺引起的连锁报错，把上面的核心包补齐、必要时 `dnf -y update` 刷新后一般会消失。

## 可选组件（对齐 Linux Mint Cinnamon 的常用程序）

Linux Mint Cinnamon 版预装了一批应用，本极简 rootfs 里一样都没有。下面按「`命令` #程序名，用途」列出，按需挑选、逐条安装；都是 Fedora 45 **官方仓库**里查得到的包（`dnf` 里一个包不在源只会报 `No match for argument`，不影响已装好的）。命令在 chroot 内以 root 执行，不需要 `sudo`。

> `cinnamon` 包已自带 System Settings 设置中心、`nemo` 文件管理器、`muffin` 窗口管理器、`cinnamon-screenshot` 截图、`cinnamon-menu-editor` 菜单编辑器等，下面不再重复。参考目录里的 `mate-*` / `metacity` 属于 MATE 桌面，与 Cinnamon 无关，无需安装。

### A. Mint 自家 X-Apps（Fedora 45 官方源可直接装）

```
dnf -y install xed          # Xed 文本编辑器，编辑文本用
dnf -y install xreader      # Xreader 文档查看器，看 PDF / PS / EPUB 用
dnf -y install xviewer      # Xviewer 图片查看器（Fedora 45 源里没有，见下方替代）
```

- `xed`、`xreader` 在 Fedora 45 官方源里确实有（`xapps` 通用库也会一并拉入），能贴近 Mint 原生外观。
- **`xviewer` 在 Fedora 45 官方源里没有**：图片查看器改用 `dnf -y install loupe`（GNOME 新图片查看器）或 `dnf -y install eog`；文本编辑器若不想用 `xed` 可换 `dnf -y install gnome-text-editor`。

### B. Mint 里预装、Fedora 官方源也有的通用应用

```
dnf -y install blueman               # 蓝牙管理器，连接蓝牙设备用
dnf -y install gparted               # GParted 分区编辑器，创建和调整分区用
dnf -y install gnome-disk-utility    # 磁盘工具，格式化、挂载、看 SMART 用
dnf -y install baobab                # 磁盘占用分析，查看文件夹大小用
dnf -y install gnome-system-monitor  # 系统监视器，查看进程和资源用
dnf -y install gnome-calculator      # 计算器，算术和科学计算用
dnf -y install gnome-calendar        # 日历，管理日程用
dnf -y install simple-scan           # 文档扫描，连接扫描仪用
dnf -y install file-roller           # 归档管理器，解压压缩包用
dnf -y install gnome-font-viewer     # 字体查看器，预览系统字体用
dnf -y install remmina               # 远程桌面客户端，RDP / VNC 连接用
dnf -y install gucharmap             # 字符映射表，输入特殊符号用
dnf -y install seahorse              # 密码和密钥管理，管理 GPG 密钥用
dnf -y install timeshift             # 系统快照与还原，备份系统用（Fedora 45 官方源有）
dnf -y install orca                  # 屏幕阅读器，无障碍朗读用
dnf -y install onboard               # 屏幕软键盘，触摸屏输入用
dnf -y install system-config-printer # 打印机配置，设置 CUPS 打印机用
dnf -y install xterm                 # XTerm 终端，最简终端用
dnf -y install gnome-online-accounts # 在线账户，接入云账号用
dnf -y install texinfo               # info 文档查看器，读 TexInfo 手册用
dnf -y install xdg-user-dirs-gtk     # 用户目录本地化，把「桌面/下载」等目录名翻成中文用
dnf -y install fcitx5 fcitx5-chinese-addons fcitx5-configtool  # Fcitx5 中文输入法及配置，输入中文用
```

> 精简取舍：`gnome-terminal` 比 `xterm` 更现代但更重，二选一即可；中文字体若还没装，先 `dnf -y install google-noto-sans-cjk-fonts`。

### C. Mint 独有程序 → Fedora 对应/替代

`mint*` 系列是 Linux Mint 自己的包，Fedora 官方源里没有同名包。对照如下（"命令"列可直接执行）：

| Mint 程序 | 用途 | Fedora 对应命令 |
|---|---|---|
| mintinstall | 软件管理器 | `dnf install` 命令行；图形前端 `dnf -y install gnome-software` |
| mintupdate | 更新管理器 | `dnf -y update` 或 `gnome-software` |
| mintsources | 软件源配置 | 编辑 `/etc/yum.repos.d/`、`dnf config-manager` |
| mintbackup | 备份工具 | `dnf -y install timeshift`，或用 `rsync` |
| mintdrivers | 驱动管理器 | Fedora 通常无需额外驱动管理器；专有驱动见 rpmfusion |
| mintreport | 系统报告 / 故障排查 | `gnome-system-monitor` + `journalctl -b -p err` |
| mintsysadm | 用户与系统管理 | `useradd` / `passwd` / `usermod`；图形前端 `dnf -y install system-config-users` |
| mintlocale | 语言设置 | `localectl set-locale LANG=zh_CN.UTF-8`，写 `/etc/locale.conf` |
| mintwelcome | 欢迎界面 | 无对应，跳过 |
| captain | 安装 `.deb` 包 | `dnf install <rpm包>`（Fedora 用 rpm，不装 deb） |
| debian-installer-launcher | 装系统到磁盘 | Fedora 用 `anaconda` / 镜像自带安装器 |
| boot-repair | 启动修复 | 无官方对应；手动 `grub2-install` + `grub2-mkconfig` |
| hplj1020 | HP 1018/1020 加纸后重新激活 | rpmfusion / `foo2zjs` |
| lightdm-settings | 登录窗口设置 | `dnf -y install lightdm-settings`（若源里有），或手写 greeter drop-in |
| pix | 图片整理与导入 | `dnf -y install loupe`（Fedora 45 无 `xviewer`） |
| mintstick | U 盘镜像写入 / 格式化 | `gnome-disk-utility` 的 Disk Image Writer，或 `dnf -y install fedora-media-writer` |
| fingwit | 指纹配置 | `dnf -y install fprintd fprintd-pam` |
| bulky | 批量重命名 | 无官方对应；用 `thunar` 的批量重命名或 `rename` 命令 |
| drawing | 简单画图涂鸦 | `dnf -y install drawing`（若源里有），或用 `gnome-paint` / `kolourpaint` |

> 上表里标"若源里有"的包（`lightdm-settings`、`drawing`）在 Fedora 各版本收录情况会变，先 `dnf info <包名>` 确认；装不上就跳过，不影响桌面。常用的图形前端/工具都在官方源，不需要像 Arch 那样配 AUR 助手。

## 首次启动设置（Linux Mint OEM 安装的实现方式与自实现）

很多"预装系统"的场景希望：装好系统后**不建真实用户**，交付给最终用户时让对方**第一次开机自己设置用户名、密码、语言和主机名**。Linux Mint 的 "OEM install (for manufacturers)" 就是干这个的。本节先讲清它的实现原理，再给一套在本项目 rootfs 上自己实现的办法。

### Mint OEM 是怎么实现的

Mint 的 OEM 安装分两个阶段，靠"一个临时账号 + 一个开机向导 + 一个完成状态"三者配合：

1. **安装阶段（厂商做）**：Ubiquity 以 OEM 模式装系统，只创建一个临时用户 `oem`（自动登录），**不创建最终用户**。装完重启直接进 `oem` 桌面。厂商可在此时装驱动、升级、加软件——但**系统级改动才保留**，`/home/oem` 里的东西不会带给最终用户，想定制新用户家目录要用 `/etc/skel`（Mint 官方发行说明明确写了这点）。
2. **首次启动（最终用户做）**：`oem` 会话每次启动都会自动运行 "Initial Setup" 向导。它其实是 `/usr/bin/oem-config`（一个设置 `GDK_SCALE` 的小 shell wrapper），内部执行 `python3 -tt /usr/lib/live-installer/main.py --oem-config`——即调用安装器 `live-installer` 的 OEM 配置模式。向导收集：语言、键盘布局、真名、登录名、密码、计算机名、是否加密家目录。
3. **收尾**：向导用收集到的信息 `useradd` 建真实用户（UID 1000）、`chpasswd` 设密码、加进各用户组，然后 `userdel` 删掉 `oem` 用户，重启进正常系统。"Inventory 已完成"的状态由系统记住，之后不再弹向导。

要点：**OEM 不是什么特殊内核或安装技术，本质就是"临时用户 + autologin + 一段开机自动运行的配置脚本 + 完成标记"**。所以极简系统完全可以自己搭一套。

### 与本项目的对应关系

| Mint OEM | fedora-Mini 对应 |
|---|---|
| 临时 `oem` 用户 | 开机由 `create-live-user.service` 创建的 `liveuser`（空密码、wheel/autologin 组） |
| `oem` 会话 autologin | `/etc/lightdm/lightdm.conf.d/50-autologin.conf` 里的 `autologin-user=liveuser` |
| `/etc/skel` 定制新用户家目录 | 同样机制（家目录每次开机从 `/etc/skel` 复制） |
| `oem-config` 向导 | 下面自实现的 `/usr/local/sbin/oem-firstboot`（用 `zenity` 弹图形对话框） |
| "向导未完成就每次弹" | 完成标记 `/etc/.oem-firstboot-done`，不存在则运行 |
| PAM 允许空密码登录临时用户 | mod 03 已给 `system-auth` / `password-auth` 加 `nullok` |

### 前提：只适用于装到磁盘后的持久系统

fedora-Mini 的 ISO 是只读 squashfs + 内存 overlay：在 **Live ISO 里**建的账号、写的标记，**重启全部丢失**。OEM 首次设置针对的是**把系统装到磁盘之后**的第一次启动——那时 `/` 是 ext4/btrfs，改动才持久。下面脚本会先检测 `/` 的文件系统类型，在 Live overlay 会话里直接退出，因此把它固化进 ISO 也不会误触发。

### 实现步骤（在装好的系统里执行，或在 `make chroot` 中固化后打包）

**第 1 步：装向导依赖**（`zenity` 提供图形输入框，Fedora 45 官方源有；已装 Cinnamon 则 GTK 依赖齐备）：

```bash
dnf -y install zenity
```

**第 2 步：写两个脚本**——一个 root 端做实际改动（`oem-apply`），一个在 `liveuser` 会话里弹图形向导并收集信息（`oem-firstboot`）。拆成两段是为了让 root 部分从 stdin 读数据，既避免密码进命令行，又避开 heredoc 套 herestring 的坑。

先写 root 端（保存为 root 所有、仅 root 可读）：

```bash
cat > /usr/local/sbin/oem-apply <<'APPLY'
#!/bin/bash
# 以 root 运行：从 stdin 依次读 6 行 realname/username/password/hostname/timezone/language
set -e
IFS= read -r realname; IFS= read -r username; IFS= read -r pass1
IFS= read -r hostname; IFS= read -r timezone; IFS= read -r language

id "$username" >/dev/null 2>&1 || useradd -m -c "$realname" -G wheel "$username"

# 密码经 stdin 传给 chpasswd：绝不拼进 shell 字符串，避免特殊字符（引号、句点）出错。
printf '%s:%s\n' "$username" "$pass1" | chpasswd

[ -n "$hostname" ] && hostnamectl set-hostname "$hostname" || true
[ -n "$timezone" ] && timedatectl set-timezone "$timezone" || true
if [ "$language" = "zh" ]; then
    dnf -y install langpacks-zh_CN >/dev/null 2>&1 || true
    printf 'LANG=zh_CN.UTF-8\n' > /etc/locale.conf
fi

# 关掉临时用户：否则下次开机 create-live-user.service 又会把它建回来。
systemctl disable --now create-live-user.service >/dev/null 2>&1 || true
rm -f /etc/lightdm/lightdm.conf.d/50-autologin.conf
userdel -r liveuser >/dev/null 2>&1 || true

touch /etc/.oem-firstboot-done
/usr/bin/systemctl reboot
APPLY
chmod 0700 /usr/local/sbin/oem-apply
```

再写图形向导（`liveuser` 会话里运行，对话框由它提供显示环境；提权走免密 sudo，把收集到的数据用管道喂给 `oem-apply`）：

```bash
cat > /usr/local/sbin/oem-firstboot <<'SCRIPT'
#!/bin/bash
# 首次启动设置向导：临时 liveuser 会话里自动运行，完成后建真实用户并收尾。
set -e

MARK=/etc/.oem-firstboot-done
[ -e "$MARK" ] && exit 0

# 只在装到磁盘的持久系统上跑；Live ISO 的 RAM overlay 里直接跳过。
root_fs=$(findmnt -no FSTYPE / 2>/dev/null || true)
case "$root_fs" in
    overlay|squashfs|tmpfs) exit 0 ;;
esac

ask() { zenity --entry --title="Initial Setup" --text="$1" 2>/dev/null || true; }

realname=$(ask "Your name (e.g. Zhang San):")
username=$(ask "Username (lowercase letters/digits, e.g. zhangsan):")
[[ "$username" =~ ^[a-z_][a-z0-9_-]*$ ]] || {
    zenity --error --text="Invalid username. Use lowercase letters, digits, - or _." 2>/dev/null || true
    exit 1
}
pass1=$(zenity --password --title="Initial Setup" --text="Choose a password:" 2>/dev/null || true)
pass2=$(zenity --password --title="Initial Setup" --text="Confirm password:" 2>/dev/null || true)
[ -n "$pass1" ] && [ "$pass1" = "$pass2" ] || {
    zenity --error --text="Passwords do not match or are empty." 2>/dev/null || true
    exit 1
}
hostname=$(ask "Computer name (e.g. mypc):")
timezone=$(ask "Timezone (e.g. Asia/Shanghai; leave blank to skip):")
language=$(ask "Language: type 'zh' for Chinese, anything else for English:")

# 用管道把 6 个值按行传给 root 端脚本；-n 保证不弹密码提示（liveuser 免密 sudo）。
printf '%s\n' "$realname" "$username" "$pass1" "$hostname" "$timezone" "$language" \
    | sudo -n /usr/local/sbin/oem-apply
SCRIPT
chmod 0755 /usr/local/sbin/oem-firstboot
```

关键点：
- **密码不落盘、不进命令行**：真名/用户名/密码等经 stdin 管道传给 `oem-apply`，`chpasswd` 也从 stdin 读。Mint 27 beta 的 issue #242 就是因为向导把真名/密码拼进 shell 字符串，导致真名含引号时 `useradd` 失败、密码以句点结尾被拒——这里从根上避开。
- **不要写成 `sudo -n bash -s <<EOF <<<"..."`**：heredoc 和 herestring 同时重定向 stdin，后者会覆盖前者，`bash -s` 收到的会是数据而非脚本体，脚本根本不执行。必须用上面"独立脚本文件 + 管道"的写法。
- **必须禁用 `create-live-user.service` 并删掉 autologin drop-in**：只 `userdel liveuser` 不够，下次开机它会被服务重新创建并继续自动登录。
- 真实用户加进 `wheel`，用**自己的密码** sudo（Fedora 默认 sudoers 的 `%wheel` 需要密码），符合"交付后由用户掌控"的预期。

**第 3 步：让向导在 `liveuser` 桌面会话自动弹出**。用 XDG autostart（`liveuser` 的家目录是从 `/etc/skel` 复制的，放这里即可）：

```bash
mkdir -p /etc/skel/.config/autostart
cat > /etc/skel/.config/autostart/oem-firstboot.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Initial Setup
Exec=/usr/local/sbin/oem-firstboot
Terminal=false
NoDisplay=true
X-GNOME-Autostart-enabled=true
EOF
```

因为 `/` 是持久磁盘且 `liveuser` 每次从 skel 重建家目录，这个 autostart 项在 OEM 阶段每次开机都会出现；向导完成后写了 `/etc/.oem-firstboot-done`，脚本第一行检测后直接退出，不再弹。

**第 4 步：交付前测试 / 重做**。在装好的系统里重跑向导（模拟最终用户）：

```bash
rm -f /etc/.oem-firstboot-done          # 清掉完成标记
systemctl enable --now create-live-user.service   # 恢复 liveuser 自动创建
cat > /etc/lightdm/lightdm.conf.d/50-autologin.conf <<'EOF'
[Seat:*]
autologin-user=liveuser
autologin-user-timeout=0
autologin-session=cinnamon
EOF
reboot
```

若要**固化进 ISO**（让从这个 ISO 装出的系统自带 OEM 首次设置），在 `make chroot` 里执行上面第 1～3 步再 `make iso`；脚本内的 Live overlay 检测会保证 ISO 本身启动时不会误弹向导。

### 与 Mint OEM 的差异（如实说明）

- **不做家目录加密**：Mint 向导可选项 `Encrypt your home folder`（ecryptfs/LUKS），本方案未实现；需要时自行配置，别当成"少了一步就是 bug"。
- **向导是 shell + zenity**，不是 Mint 的 Python `live-installer` GUI；字段也少（无键盘布局、无加密），够用且依赖极小。
- **Mint 的 `/home/oem` 改动不保留**：本项目同理，`liveuser` 家目录每次从 skel 重建，定制请改 `/etc/skel`，别改 `/home/liveuser`。
- **完成标记是文件**：Mint 靠安装器状态判断，这里用 `/etc/.oem-firstboot-done`，语义一致、便于重做。

## 在定制 ISO 中加入官方安装器（Anaconda）与 OEM 安装

上一节的做法**不装官方安装器**：ISO 只把系统写到磁盘，首启设置靠自写的 `zenity` 向导。本节讲另一条路线——把 Fedora 官方安装器 **Anaconda** 放进 ISO，让最终用户走一遍真正的安装界面，并用官方的 **Initial Setup**（kickstart 的 `firstboot`）实现 OEM 首启设置。两条路线都能达成 OEM，但**不要同时启用两套首启向导**（`initial-setup.service` 和 `oem-firstboot.desktop` 二选一，否则开机弹两次）。

### 可行性结论与已核实事实（Fedora 45）

| 事实 | 来源 |
|---|---|
| `anaconda` 45.30 在官方源，是安装器主包（硬依赖仅 `anaconda-tui`） | Fedora 官方包库 |
| `anaconda-live` 45.30 提供 Live 安装入口 `/usr/bin/liveinst` 与 `liveinst.desktop`（`Install to Hard Drive`） | Fedora 官方包库 |
| `initial-setup` 0.3.106 仍活跃维护（2026-10 还在修 serial console），提供 `initial-setup.service` | 同上 |
| `initial-setup-gui` 提供图形向导，但拉进 `anaconda-gui` + `gtk3` + 一批 `initial-setup-gui-wayland-*` 后端包 | 同上 |
| `firstboot --enable`（可加 `--reconfig`）是官方 kickstart 命令；启用时**必须已安装 `initial-setup`** | Fedora / RHEL kickstart 文档 |
| 安装时**没建非 root 用户** → 首启 Initial Setup 会启动并让最终用户建用户；安装时已建 → 首启不弹 | Fedora 安装指南「安装后」章节 |

结论：**OEM 不是 Anaconda 里的一个按钮，而是「安装阶段不建用户 + `firstboot --enable` + 首启 Initial Setup 向导」三件事的组合**——这就是 Mint OEM 的 Fedora 原生等价物。

### 三条路线怎么选

- **路线 A（推荐）：不改 Anaconda 代码，用 kickstart + 双启动项控制。** 引导菜单加两个入口，分别指向普通 ks 和 OEM ks；OEM 那份不写 `user`、加 `firstboot --enable`。改动最小，最经得起 Fedora 升级。
- **路线 B（不推荐）：给 Anaconda 加自定义 spoke**。理论上能往欢迎页塞一个 OEM 开关，但要改它的 Python 包再覆盖成 RPM，每次升级都得重做。
- **路线 C（退路）：装 Anaconda 但沿用上一节的首启向导**。安装器只负责写盘，首启继续用 `oem-firstboot` + `zenity`。当原生 Initial Setup 在本镜像里跑不通时用这条。

### 前提认知：两份 kickstart 不要搞混

本项目 `minimal.ks` 是 lmc 在 `--fs-image` 模式下读分区大小、检查 dracut-live 用的，它的 `rootpw --plaintext root` 注释明写 "the rootpw above is not applied"。**它不是安装用户系统时的 kickstart**。OEM 必须另写一份「安装用 ks」，不要去改 `minimal.ks`——改了也不生效，还可能破坏 ISO 构建。

### 落地步骤（路线 A）

**第 1 步：在 chroot 里装 Anaconda 与 Initial Setup**

先决定 TUI 还是 GUI。TUI 轻得多，适合极简底座；GUI 接近官方安装体验，但体积会涨几百 MB：

```bash
set -e
# TUI 路线（轻）：安装器文本界面 + Live 安装入口 + 文本首启向导
dnf -y install anaconda anaconda-live anaconda-tui initial-setup

# 若要 GUI：改用下面这组（会拉进 gtk3、anaconda-gui 和多个 wayland 后端包）
# dnf -y install anaconda anaconda-live anaconda-gui initial-setup initial-setup-gui
```

> **必须带 `anaconda-live`**：Fedora 45 上 `/usr/bin/liveinst`、`/usr/share/applications/liveinst.desktop`（`Install to Hard Drive`）与 `/etc/xdg/autostart/liveinst-setup.desktop` 都由 `anaconda-live` 提供；只装 `anaconda` 会缺少 Live 安装入口，进 Live 桌面后既没菜单项也无法执行 `liveinst`。
> `initial-setup-gui` 会连带安装 `initial-setup-gui-wayland-*`（generic/cosmic/plasma/sway/miriway/miracle）等后端；装之前先 `dnf info` 看体积，确认你接受 ISO 膨胀。

**第 2 步：查清 ISO 里的安装源布局（本机无法替你验证，必须实测）**

官方 Live ISO 的 `liveinst` 会自动把 ISO 内的 squashfs 挂成 Anaconda 的安装源。本项目用 `--fs-image` 打包，布局可能不同。先把生成的 ISO 挂上看清楚，再决定 `inst.repo=` 怎么写（假设你的挂载路径为 `/mnt/fm-iso`，请按实际替换）：

```bash
mkdir -p /mnt/fm-iso
sudo mount -o loop dist/*.iso /mnt/fm-iso
find /mnt/fm-iso -maxdepth 3 \( -name '*.img' -o -name 'squashfs*' -o -name 'LiveOS' \) -print
ls -la /mnt/fm-iso
sudo umount /mnt/fm-iso
```

在虚拟机里从 ISO 启动进 Live 会话，先确认安装器入口是否存在：

```bash
rpm -qa 'anaconda*' 'initial-setup*'
command -v liveinst || dnf provides '*/bin/liveinst'
rpm -ql anaconda-live 2>/dev/null | grep -E 'bin/liveinst|\.desktop$'
cat /usr/share/applications/liveinst.desktop 2>/dev/null | grep -E '^(Name|Exec|NoDisplay)='
```

Fedora 45 上 `/usr/bin/liveinst` 由 `anaconda-live` 提供（不是旧版那个独立的 `anaconda-liveinst` 包）。Anaconda **不会像普通应用那样出现在程序菜单里**：上游 `liveinst.desktop` 常带 `NoDisplay=true`，官方 Live ISO 是靠引导菜单的「Install Fedora / Install to Hard Drive」入口或桌面欢迎程序启动的。所以启动安装器用下面两种方式之一：

- 命令行 `sudo liveinst`（或 `liveinst --repo=hd:LABEL=FEDORA_LIVE:/`，具体参数按上一步 `find` 出来的实际路径调整）；
- 按第 4 步在 GRUB 里加安装入口，开机直接进安装器（推荐）。

若确实想在程序菜单里看到图标，按上面 `cat` 的结果确认本机 `liveinst.desktop` 是否带 `NoDisplay=true`，去掉后重新打包。确认安装器能识别安装源后再往下做双启动项。

> 如果 `liveinst` 不存在或报找不到安装源，说明 `--fs-image` 布局不能直接当安装介质，这一步跑不通就走路线 C，别在引导菜单上浪费时间。

**第 3 步：写两份安装用 kickstart，放进 ISO 可访问位置**

普通版 `normal.ks` 按你平时装系统的写法建用户。OEM 版 `oem.ks` 的关键是**不写 `user` 行**，并加 `firstboot --enable`（以下假设你的临时目录为 `/tmp/fm-ks`，请按实际替换）：

```bash
mkdir -p /tmp/fm-ks
cat > /tmp/fm-ks/oem.ks <<'EOF'
# OEM 安装用 kickstart：不建真实用户，首启由 Initial Setup 建
lang en_US.UTF-8
keyboard us
timezone Asia/Shanghai
authselect --useshadow --passalgo=sha512
# 交付后至少要有办法进系统：设一个临时 root 密码，或在 Anaconda 交互界面里改
rootpw --plaintext change-me-before-shipping
firstboot --enable
# 安装源：按第 2 步实测结果改。下面是示例，未必适用于 --fs-image 布局
repo --name=fedora --cost=100 --baseurl=file:///run/install/repo
network --bootproto=dhcp --activate
firewall --disabled
bootloader --location=mbr
clearpart --all --initlabel
autopart --type=plain
%packages --nocore
@^minimal-environment
initial-setup
%end
EOF
```

> 提醒：`--reconfig` 会额外打开 root 密码、时间日期、网络主机名等选项；只想要"建用户 + 设密码"就保持 `firstboot --enable` 不带 `--reconfig`。OEM 交付前记得改掉示例里的临时 root 密码。

把 ks 放进 ISO 根目录（挂载后可写，或用 `xorriso` 重新生成镜像时加入），启动时用 `inst.ks=hd:LABEL=FEDORA_LIVE:/oem.ks` 指向它。

**第 4 步：在引导菜单加 OEM 入口**

本项目的 grub 模板由 `build.sh` 的 `prepare_lorax_templates()` 在构建时从 `/usr/share/lorax/templates.d/` 复制并 sed 修改，不是仓库里现成文件。要持久生效，在该函数末尾、`judge "Prepare lorax templates"` 之前追加一段，往 `grub2-*.cfg` 和 `isolinux.cfg` 插入 OEM 菜单项（下面是示意，**具体文本要按你本机模板里的 menuentry 格式调整**）：

```bash
# 示意：在 prepare_lorax_templates() 的 while 循环里，对 grub2-*.cfg 追加
# menuentry 'Install (OEM mode)' --class fedora --class gnu-linux {
#     linuxefi /images/pxeboot/vmlinuz inst.stage2=hd:LABEL=FEDORA_LIVE \
#         inst.ks=hd:LABEL=FEDORA_LIVE:/oem.ks rd.live.image quiet
#     initrdefi /images/pxeboot/initrd.img
# }
```

一次性验证可以直接挂载 ISO 改 `EFI/BOOT/grub.cfg` 和 `isolinux.cfg`，再用 `xorriso` 重写镜像；确认能进 OEM 安装后，再把改动固化进 `build.sh`。

**第 5 步：处理 liveuser 自动登录冲突**

装出来的 OEM 系统里，`create-live-user.service` 和 `50-autologin.conf` 会抢在 Initial Setup 前自动登录 `liveuser`，把向导盖掉。在 OEM ks 的 `%post` 段里加下面这些命令（这是 kickstart 片段，粘进 `oem.ks` 的 `%post` ... `%end` 之间，不是单独的 shell 脚本）：

```
systemctl disable create-live-user.service || true
rm -f /etc/lightdm/lightdm.conf.d/50-autologin.conf
```

**第 6 步：打包与验证**

```bash
make iso
```

在虚拟机里从 OEM 入口启动，依次确认：① 安装器正常起来且能识别安装源；② 走完安装后重启不建普通用户；③ 首启自动弹 Initial Setup 并能建用户设密码；④ 向导完成后不再弹、能正常登录。四项都过才算通。

### 安装后清理：Anaconda 不会自动删除

从本项目的 Live ISO 安装到硬盘时，Anaconda 的 live payload 是把 live rootfs 内容 rsync 到目标系统，因此 **Anaconda、Initial Setup 以及 live 专属服务都会被原样保留在装好的系统里，不会自动卸载**。Fedora 官方「安装后自动移除 Anaconda」的请求（[Bug 1636796](https://bugzilla.redhat.com/show_bug.cgi?id=1636796)、[Bug 2218466](https://bugzilla.redhat.com/show_bug.cgi?id=2218466)）多年未实现、均以 EOL 关闭，Fedora 45 也无自动清理机制；只有 DVD / netinstall 按仓库装包的路线才不会带入安装器。

在**装好的目标系统**里按需手动卸载（重启进新系统后再执行，不要在安装器运行中的 `%post` 里卸正在使用的组件）：

```bash
# 1) 先预览连带依赖（'anaconda*' 已覆盖 anaconda-live，显式列出以免漏掉 Live 入口）
sudo dnf remove --dry-run 'anaconda*' 'anaconda-live' 'initial-setup*'

# 2) 正式卸载（路线 A 第一轮先只删 anaconda*，见下方取舍）
sudo dnf -y remove 'anaconda*' 'anaconda-live' 'initial-setup*'
sudo dnf -y autoremove        # 清理剩余孤立依赖

# 3) 核对 liveinst 入口、桌面项与自启项是否已一并移除
command -v liveinst || echo "liveinst 已移除"
ls -1 /usr/share/applications/liveinst.desktop \
      /etc/xdg/autostart/liveinst-setup.desktop 2>/dev/null || echo "liveinst 桌面/自启项已移除"
rpm -qa 'anaconda*' 'initial-setup*'
```

若此前手工覆盖过 `.desktop` 或自启文件、包卸载后仍有残留，再手动删：

```bash
sudo rm -f /usr/share/applications/liveinst.desktop /etc/xdg/autostart/liveinst-setup.desktop
```

与 OEM 路线的取舍：

- 路线 A 依赖 **Initial Setup** 完成首启建用户，所以**首启向导跑完之前不要删 `initial-setup` / `initial-setup-gui`**；第一轮先删 `anaconda*`（含 `anaconda-live`），这样 `liveinst`、桌面项与自启项都已清掉，等用户建好、向导不再弹之后再卸 `initial-setup*`。
- 路线 C 用 `oem-firstboot` 自建向导，则 Anaconda 与 `initial-setup*` 都可以在安装完成后一次全卸，并顺手清理 `create-live-user.service` 与 `50-autologin.conf`（第 5 步已在 `%post` 中禁用）。
- `dnf remove` 会连带删除 `anaconda-live`、`blivet*`、`libreport-anaconda`、`NetworkManager-team` 等依赖，从而一并去掉 `/usr/bin/liveinst`、`liveinst.desktop`（`Install to Hard Drive`）与 `liveinst-setup.desktop` 自动启动；先跑 `--dry-run` 看清范围再确认。

### 三个必须实测的点（本机无法替你验证）

1. **安装源识别**：`--fs-image` 布局下 Anaconda 能否认出 payload 源，取决于第 2 步看到的实际目录结构，`inst.repo=` 要按实测结果写。
2. **Initial Setup 的功能集**：Fedora 45 的 `initial-setup` 0.3.106 包文件列表里，GUI/TUI spokes 主要只有 EULA；早期文档（F31 / RHEL 8）描述的"创建用户 + 语言 + 键盘 + 时区"完整选项是否仍在，得实际启动一次确认，不能只看旧文档。
3. **体积**：GUI 路线拉进的依赖会让 ISO 明显变大；TUI 路线轻但用户体验差。按你的交付场景权衡。

### 与上一节的关系

上一节的 `oem-firstboot` 是自包含、依赖极小的实现，已经能完成 OEM 首启设置；本节的原生路线更"正规"，但多出 Anaconda 体积和安装源不确定性。**建议先在虚拟机按第 2 步验证原生路线能不能识别安装源**：能，就用路线 A；不能，就用路线 C（Anaconda 只装系统，首启沿用上一节脚本）。两条路线不要同时启用首启向导。

## 注意事项

- **完整环境组路径不要最小化**：走上面的完整安装流程时用 `@cinnamon-desktop-environment` 环境组，不要用 `@^xfce-desktop` 那种最小组，也不要加 `install_weak_deps=False`；完整组靠弱依赖拉入 slick-greeter、应用和翻译。排查问题时才改用「最小化安装」小节的最小集合，两条路径都保留 dnf 默认弱依赖。
- **不需要额外的 PolicyKit 代理**：`cinnamon` 包自身提供 `PolicyKit-authentication-agent application()`，不用装 `xfce-polkit`。但 `polkit.service` 仍需显式 `systemctl enable`——`dnf --installroot` 不应用 systemd presets。
- **显示管理器**：用 `systemctl enable --force lightdm.service`，因为 display manager 共享 `display-manager.service` 别名，强制启用可避免与已有 DM 冲突。
- **多桌面共存**：若 rootfs 里同时装了 XFCE 等环境，autologin 配置中的 `autologin-session=cinnamon` 保证进肉桂会话；LightDM 登录界面也可手动选会话。
- **会话选择**：肉桂默认 X11 会话 `cinnamon.desktop`；显卡驱动异常时可在登录界面选 `cinnamon2d`（软件渲染）会话排查。Wayland 会话仍属实验性质。
- **共享的 rootfs/ISO 修复**：账号/PAM/nullok、getty、介质校验、Lorax 模板等修复对肉桂同样适用，见 `docs/xfce-customization.md` 第 6、7 节。
- **语言包**：Fedora 安装 `langpacks-zh_CN` 时自动生成 locale，不需要 `locale-gen`（Debian 命令）；但安装时不要禁用弱依赖，否则翻译包拉不进来。
- **重新生成 ISO**：改动都在 rootfs 里，必须重新执行 `make iso`；CI 上需提交推送后重跑 workflow。
