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
```

退出 chroot 后在宿主机执行 `make iso`，生成的 ISO 即可直接进中文肉桂桌面。

## 最小化安装（从头测试）

只装 `cinnamon` 会进桌面但**窗口没有标题栏**，因为窗口装饰/会话相关的组件没到位。最小集合要把这些包显式列出来：

```bash
set -e

# 1. 最小可启动集合：cinnamon 本体之外，必须显式列出窗口装饰/会话相关包
dnf -y install cinnamon cinnamon-session cinnamon-settings-daemon \
               cinnamon-themes cinnamon-desktop cinnamon-menus muffin cjs \
               lightdm slick-greeter-cinnamon xorg-x11-server-Xorg \
               langpacks-zh_CN

# 2. 启用显示管理器并设默认 locale
systemctl enable lightdm.service
printf 'LANG=zh_CN.UTF-8\n' > /etc/locale.conf

# 3. 自检：命令或包缺一个都会导致进桌面但窗口没有标题栏
command -v cinnamon cinnamon-session muffin cjs lightdm Xorg
rpm -q cinnamon cinnamon-session cinnamon-themes cinnamon-desktop muffin cjs
test -f /usr/share/xsessions/cinnamon.desktop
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

## 注意事项

- **完整环境组路径不要最小化**：走上面的完整安装流程时用 `@cinnamon-desktop-environment` 环境组，不要用 `@^xfce-desktop` 那种最小组，也不要加 `install_weak_deps=False`；完整组靠弱依赖拉入 slick-greeter、应用和翻译。排查问题时才改用「最小化安装」小节的最小集合，两条路径都保留 dnf 默认弱依赖。
- **不需要额外的 PolicyKit 代理**：`cinnamon` 包自身提供 `PolicyKit-authentication-agent application()`，不用装 `xfce-polkit`。但 `polkit.service` 仍需显式 `systemctl enable`——`dnf --installroot` 不应用 systemd presets。
- **显示管理器**：用 `systemctl enable --force lightdm.service`，因为 display manager 共享 `display-manager.service` 别名，强制启用可避免与已有 DM 冲突。
- **多桌面共存**：若 rootfs 里同时装了 XFCE 等环境，autologin 配置中的 `autologin-session=cinnamon` 保证进肉桂会话；LightDM 登录界面也可手动选会话。
- **会话选择**：肉桂默认 X11 会话 `cinnamon.desktop`；显卡驱动异常时可在登录界面选 `cinnamon2d`（软件渲染）会话排查。Wayland 会话仍属实验性质。
- **共享的 rootfs/ISO 修复**：账号/PAM/nullok、getty、介质校验、Lorax 模板等修复对肉桂同样适用，见 `docs/xfce-customization.md` 第 6、7 节。
- **语言包**：Fedora 安装 `langpacks-zh_CN` 时自动生成 locale，不需要 `locale-gen`（Debian 命令）；但安装时不要禁用弱依赖，否则翻译包拉不进来。
- **重新生成 ISO**：改动都在 rootfs 里，必须重新执行 `make iso`；CI 上需提交推送后重跑 workflow。
