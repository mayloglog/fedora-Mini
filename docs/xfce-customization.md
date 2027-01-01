# XFCE 定制踩坑指南

本文记录在 `minimal.ks` + `dnf --installroot` 构建的 rootfs 上安装 XFCE 时遇到的坑，供基于 `make chroot` → 定制 → `make iso` 工作流的定制者参考。CI 的端到端实现见 `test/test-xfce-build.sh`。

## 示例安装流程（进入 chroot 后直接粘贴运行）

前置条件：已执行 `make chroot` 生成 `new_building_os`，并在宿主机恢复 chroot 的 DNS（见第 8 节）。`liveuser` 账号**不在构建时创建**，而是由 `mods/03-live-account-mod` 安装的 `create-live-user.service` 在开机时创建（详见第 6 节），因此 chroot 里看不到它是正常的。

进入 chroot 后，把下面整段粘贴执行：

```bash
set -e

# 1. 安装 XFCE 组件：核心组 + 显示管理器 + X server + D-Bus/PolicyKit + 系统信息工具 + 网络管理组件
#    systemd-pam 提供 pam_systemd.so，让 LightDM 会话注册到 systemd-logind；缺它时
#    xfce-polkit 取不到 subject，登录后弹空白 "XFCE PolicyKit Agent" 错误框。
#    网络管理组件：NetworkManager（底座通常已装）+ nm-applet 托盘 + nm-connection-editor 图形编辑。
dnf -y install --setopt=install_weak_deps=False \
    @^xfce-desktop lightdm xorg-x11-server-Xorg \
    dbus-x11 dbus-daemon dbus-tools polkit xfce-polkit systemd-pam \
    xfce4-taskmanager hardinfo2 \
    NetworkManager network-manager-applet nm-connection-editor \
    || dnf -y install --setopt=install_weak_deps=False \
        xfce4-session xfwm4 xfce4-panel xfdesktop xfce4-settings \
        thunar xfce4-terminal xfce4-appfinder \
        lightdm xorg-x11-server-Xorg \
        dbus-x11 dbus-daemon dbus-tools polkit xfce-polkit systemd-pam \
        xfce4-taskmanager hardinfo2 \
        NetworkManager network-manager-applet nm-connection-editor

# 2. 启用 systemd 单元（--installroot 不应用 presets）
systemctl enable dbus.socket dbus-daemon.service polkit.service lightdm.service NetworkManager.service
systemctl --global enable dbus.socket dbus-daemon.service

# 3. 中文语言包与默认 locale（不要禁用弱依赖，否则翻译包装不进来）
dnf -y install langpacks-zh_CN
printf 'LANG=zh_CN.UTF-8\n' > /etc/locale.conf

# 4. LightDM 自动登录（依赖空密码的 liveuser 账号，开机时由服务创建）
mkdir -p /etc/lightdm/lightdm.conf.d
cat > /etc/lightdm/lightdm.conf.d/50-autologin.conf <<'EOF'
[Seat:*]
autologin-user=liveuser
autologin-user-timeout=0
EOF

# 5. 自检：缺任何一个都会让桌面登录出问题
command -v dbus-launch
command -v hardinfo2
command -v xfce4-taskmanager
test -x /usr/libexec/xfce-polkit || command -v xfce-polkit
test -f /usr/lib64/security/pam_systemd.so #缺它登录会话不注册到 logind，弹空白 XFCE PolicyKit Agent 错误框
command -v nm-applet
command -v nm-connection-editor
test -s /etc/pam.d/system-auth
```

退出 chroot 后在宿主机执行 `make iso`，生成的 ISO 即可直接进中文桌面。各步骤的原因和故障症状见下文。

肉桂（Cinnamon）桌面的完整安装流程已拆到 `docs/cinnamon-customization.md`，本文专注 XFCE 最小化安装。

## 1. 为什么这些坑会出现

工程用 `dnf --installroot` 直接构建 rootfs，`livemedia-creator --fs-image` 跳过 Anaconda 安装阶段。因此 Anaconda/kickstart 负责的事情全都不会发生：

- `minimal.ks` 里的 `rootpw`、`authselect`、`lang` 等指令不生效；
- systemd presets 不应用，绝大多数 unit 保持默认禁用；
- 组安装（`dnf install @^xfce-desktop`）默认丢弃弱依赖（Recommends），大量 XFCE 生态组件不会被拉入。

定制时凡是依赖上述机制的，都要在 chroot 里显式处理。

## 2. 安装 XFCE 必须显式补齐的包

用 `--setopt=install_weak_deps=False` 安装组时，以下命令中的附加包都要显式列出：

```bash
dnf -y install --setopt=install_weak_deps=False \
    @^xfce-desktop lightdm xorg-x11-server-Xorg \
    dbus-x11 dbus-daemon dbus-tools polkit xfce-polkit systemd-pam \
    xfce4-taskmanager hardinfo2 \
    NetworkManager network-manager-applet nm-connection-editor
```

| 包 | 作用 | 缺失时的症状 |
| --- | --- | --- |
| `lightdm` | 显示管理器 | 无法到图形登录界面 |
| `xorg-x11-server-Xorg` | X server | 桌面起不来 |
| `dbus-x11` | 提供 `dbus-launch` | 弹窗 `Unable to contact settings server: Failed to execute child process "dbus-launch"` |
| `dbus-daemon` / `dbus-tools` | 会话/系统总线及工具 | 同上，xfconfd、设置服务无法连总线 |
| `polkit` | polkitd 守护进程 | 授权请求没人处理 |
| `xfce-polkit` | XFCE 认证代理 | 登录后弹 `XFCE PolicyKit Agent` 错误框（`polkit_agent_listener_register` 失败） |
| `systemd-pam` | 提供 `/usr/lib64/security/pam_systemd.so`，把登录会话注册到 `systemd-logind` | 登录后弹**空白** `XFCE PolicyKit Agent` 错误框（`polkit_agent_listener_register` 断言 `POLKIT_IS_SUBJECT(subject)` 失败），polkit 提权（挂载 U 盘、`pkexec` 等）失效 |
| `xfce4-taskmanager` | 系统监视器 | 无任务管理器 |
| `hardinfo2` | 系统信息程序 | 无系统信息查看器 |
| `NetworkManager` | 网络管理守护进程（底座通常已装） | 无网络、无 `nmcli` |
| `network-manager-applet` | 托盘网络图标 `nm-applet` | 面板/托盘没有网络图标，无法图形化切换连接 |
| `nm-connection-editor` | 图形化网络连接编辑器 | 无法在 GUI 里编辑有线/Wi-Fi/VPN 连接 |

> **修补：空白 `XFCE PolicyKit Agent` 弹框**。`polkit` 和 `xfce-polkit` 都在时仍可能弹空白错误框，原因是 `authselect` 生成的 `system-auth` 与 LightDM 的 PAM 栈只以 `-session optional pam_systemd.so` 引用该模块，而 `--setopt=install_weak_deps=False` 没把 `systemd-pam` 拉进来：登录照常成功，但会话没有注册进 `systemd-logind`，`xfce-polkit` 取不到当前进程的 `PolkitUnixSession` subject，注册失败。补装即可修复：
>
> ```bash
> dnf -y install systemd-pam
> ls -l /usr/lib64/security/pam_systemd.so #确认已生成
> ```
>
> 另注：Fedora 45 的 `polkit.service` 已无 `[Install]` 段，靠 D-Bus 激活；`systemctl enable polkit.service` 会提示没有安装配置，属正常现象，不影响 polkit 工作。
>
> 网络管理：`xfce4-network-manager-plugin` 在 Fedora 仓库已不提供，XFCE 下直接使用 `network-manager-applet`（`nm-applet` 托盘图标）+ `nm-connection-editor`（连接编辑器），并在 `/etc/xdg/autostart` 加入 `nm-applet` 自启（包已自带 `nm-applet.desktop`，装完即可）；`xfce4-panel` 的 `Status Tray Plugin` 负责显示该图标。

## 3. systemd presets 不生效，需要手动 enable

```bash
systemctl enable dbus.socket dbus-daemon.service polkit.service
systemctl --global enable dbus.socket dbus-daemon.service
systemctl enable lightdm.service NetworkManager.service
```

`--global` 作用于所有用户级 unit（session bus），只做 `systemctl enable` 不会启用用户态单元。`NetworkManager` 是底座已有的网络服务，装了 `nm-applet`/`nm-connection-editor` 后要保持启用。

> Fedora 45 的 `polkit.service` 没有 `[Install]` 段（靠 D-Bus 激活），`systemctl enable polkit.service` 会提示 "no installation config"，可忽略；这句保留是为了兼容旧版本。

## 4. 中文语言包

Fedora 安装语言包时自动生成 locale，**不需要** `locale-gen`（那是 Debian 的命令）：

```bash
dnf -y install langpacks-zh_CN
printf 'LANG=zh_CN.UTF-8\n' > /etc/locale.conf
```

注意：`langpacks-zh_CN` 是元包，通过弱依赖拉入 `glibc-langpack-zh` 和各应用翻译，安装它时**不要**带 `install_weak_deps=False`，否则装了空壳、界面仍是英文。

## 5. 自动登录

在 `/etc/lightdm/lightdm.conf.d/50-autologin.conf` 写入：

```ini
[Seat:*]
autologin-user=liveuser
autologin-user-timeout=0
```

要点：

- `timeout=0` 跳过倒数，直接进桌面；
- 部分版本要求用户在 `autologin` 组——`create-live-user.service` 创建账号时已经把 `liveuser` 加进 `wheel,autologin`，无需手动 `usermod`；
- 自动登录依赖空密码账号，见下一节。

## 6. 控制台账号与 PAM

`dnf --installroot` 不会创建 Live 用户，也不会生成 PAM 配置（authselect 的 `system-auth` 是 `%ghost` 生成文件）。`mods/03-live-account-mod` 负责：

1. 安装 `authselect`，执行 `authselect select minimal --force`（或 `local`，视发行版而定）生成 `/etc/pam.d/system-auth`；
2. 给 `pam_unix.so` 加 `nullok`，否则空密码被 PAM 拒绝，即使账号存在也报 `Login incorrect`；
3. 用 `passwd -d root` 清空 root 密码；
4. 写入 `/etc/sudoers.d/10-liveuser-live`（wheel 免密 sudo）和开机服务 `create-live-user.service`。

**Live 用户 `liveuser` 是开机时创建的**，不在构建时创建。开机服务在显示管理器启动前执行 `/usr/local/sbin/create-live-user`，核心是 `useradd -m -G wheel,autologin liveuser` + `passwd -d liveuser`。因为用了 `-m`，每次开机都会把 `/etc/skel` 复制成一份全新的 `/home/liveuser`——所以：

- chroot / Cubic 里看不到 `liveuser` 账号和家目录是正常的，不要手动 `useradd`（家目录一旦预先存在，`useradd -m` 会跳过 skel 复制，定制配置就失效）；
- 想让个性化设置生效，把 `.bashrc` / `.bash_profile` / `.config` 等放进 `/etc/skel`，开机自动生成；
- 家目录在内存 overlay 中，重启后改动丢失，这是 Live 的正常行为。

参见 `mods/03-live-account-mod/install.sh`。

## 7. ISO 启动阶段的相关修复

这些在 `build.sh` 中处理，定制者只需了解：

- **默认启动项触发介质校验**：Lorax 模板里 `set default="1"` 指向 "Test this media"，且内核参数含 `rd.live.check`。构建时复制模板到 `lorax-templates/`，把默认项改为 `0`，并从所有文本配置中移除 `rd.live.check`、`quiet`、`rhgb`，追加 `audit=0 loglevel=4`（去掉 quiet 后避免内核 audit 消息刷屏）。
- **假死无登录提示**：`make chroot` 构建的 rootfs 没有 getty，需 `systemctl enable getty@tty1.service serial-getty@ttyS0.service`（在 `mods/85-cleanup-mod/install.sh` 中）。
- **rootfs 内 `/root` 是 `0700`**：CI 测试的成功标记要写到 `/var/tmp` 之类的世界可写路径，否则宿主机普通用户无法 stat。

## 8. chroot 内 dnf 的 DNS

`build_rootfs()` 末尾会清理 rootfs 的 `resolv.conf`。再次进入 chroot 装包前需要恢复：

```bash
sudo cp -L /etc/resolv.conf new_building_os/etc/resolv.conf
```

## 9. 可选：把 Fedora 官方 ISO 安装器（Anaconda）装进定制 ISO

本项目用 `livemedia-creator --fs-image` 打包，默认**不包含** Anaconda，生成的 ISO 只能进 Live 桌面，不能直接把系统装到硬盘。若希望 ISO 兼具安装器功能，在 chroot 里按需执行下面其中一组：

```bash
# TUI 路线（轻，适合极简底座）：安装器文本界面 + Live 安装入口 + 文本首启向导
dnf -y install anaconda anaconda-live anaconda-tui initial-setup

# GUI 路线（接近官方安装体验，但会拉进 gtk3、anaconda-gui 与多个 wayland 后端包，体积明显增大）
# dnf -y install anaconda anaconda-live anaconda-gui initial-setup initial-setup-gui
```

> **必须带 `anaconda-live`**：Fedora 45 上 `/usr/bin/liveinst`、`/usr/share/applications/liveinst.desktop`（`Install to Hard Drive`）与 `/etc/xdg/autostart/liveinst-setup.desktop` 都由 `anaconda-live` 提供（如 `anaconda-live-45.30-1.fc45.noarch`）。只装 `anaconda` 的话安装器主程序在，但 Live 启动入口不存在。
> `initial-setup-gui` 会连带安装 `initial-setup-gui-wayland-*`（generic/cosmic/plasma/sway/miriway/miracle）等后端，装前先用 `dnf info` 确认可接受的体积增量。

装完核对安装器入口是否真的存在：

```bash
rpm -qa 'anaconda*' 'initial-setup*'
command -v liveinst || dnf provides '*/bin/liveinst'
rpm -ql anaconda-live 2>/dev/null | grep -E 'bin/liveinst|\.desktop$'
cat /usr/share/applications/liveinst.desktop 2>/dev/null | grep -E '^(Name|Exec|NoDisplay)='
```

**为什么程序菜单里找不到 Anaconda、怎么启动安装器**：Anaconda 默认不作为普通桌面应用出现在应用菜单里；上游 `liveinst.desktop` 常带 `NoDisplay=true`，官方 Live ISO 是靠引导菜单的「Install Fedora / Install to Hard Drive」入口或桌面欢迎程序启动的。因此有两种正常启动方式：

- **推荐**：在 GRUB 菜单加一个安装入口直接进 Anaconda（写法见 `docs/cinnamon-customization.md`「第 4 步：在引导菜单加 OEM 入口」）。
- **进 Live 桌面后命令行拉起**：`sudo liveinst`（其内部走 polkit 提权）；若希望菜单里显示图标，先按上面的 `cat` 确认本机 `.desktop` 是否含 `NoDisplay=true`，去掉后重新打包。

要点：

- `minimal.ks` 只是 `livemedia-creator --fs-image` 读取分区大小用的，**不是**安装用户系统时的 kickstart；不要改它，安装用 ks 要另写。
- `--fs-image` 布局下 Anaconda 能否识别 ISO 内的安装源必须实测（挂载 ISO 看 `LiveOS/` 与 `squashfs*`，进 Live 会话跑 `liveinst --repo=hd:LABEL=FEDORA_LIVE:/` 或按实测路径调整）；若识别不了，这个 ISO 就不能直接当安装介质。
- 若要进一步做「双启动项 / OEM 安装 / 首启建用户」，完整步骤见 `docs/cinnamon-customization.md` 的「在定制 ISO 中加入官方安装器（Anaconda）与 OEM 安装」；其中 `%post` 需在 OEM kickstart 里禁用 `create-live-user.service` 与 `/etc/lightdm/lightdm.conf.d/50-autologin.conf`，避免自动登录盖掉首启向导。
- 装完 Anaconda 后重新执行 `make iso`，并务必按上面的入口检查与安装源实测结果验收。

### 装完后 Anaconda 会自动删除吗？

**不会。** 从 Live ISO 安装到硬盘时，Anaconda（live payload）是把 live rootfs 的内容直接 rsync 到目标系统，因此 rootfs 里装的 `anaconda*`、`anaconda-live`、`initial-setup*` 以及 live 专属服务都会一并留在装好的系统里。Fedora 官方关于「安装后自动移除 Anaconda」的请求（[Bug 1636796](https://bugzilla.redhat.com/show_bug.cgi?id=1636796)、[Bug 2218466](https://bugzilla.redhat.com/show_bug.cgi?id=2218466)）长期未实现、均以 EOL 关闭，Fedora 45 也没有查到自动清理机制。只有 DVD / netinstall 那种按仓库装包的路线才不会把 Anaconda 带进目标系统。

在**装好的目标系统**里按需手动卸载（重启进新系统后再执行，不要在安装器运行中的 `%post` 里卸正在使用的组件）：

```bash
# 1) 先预览会连带删掉哪些包（'anaconda*' 已覆盖 anaconda-live，显式列出以免漏掉 Live 入口）
sudo dnf remove --dry-run 'anaconda*' 'anaconda-live' 'initial-setup*'

# 2) 正式卸载（若依赖 Initial Setup 做首启建用户，先只删 anaconda*，见下方说明）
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

两点注意：

- `anaconda*` 会连带卸掉 `anaconda-live`、`blivet*`、`libreport-anaconda`、`NetworkManager-team` 等依赖，从而一并清掉 `/usr/bin/liveinst`、`liveinst.desktop`（`Install to Hard Drive`）与 `liveinst-setup.desktop` 自动启动；务必先看 `dnf remove --dry-run` 的输出。
- 若要靠 **Initial Setup** 做首次建用户，第一轮只删 `anaconda*`（含 `anaconda-live`），等首启向导跑完再卸 `initial-setup*`；若首启用的是自写向导，可一次全卸。此外 `create-live-user.service` 与 `/etc/lightdm/lightdm.conf.d/50-autologin.conf` 也会从 live rootfs 带进目标系统，需在 OEM kickstart 的 `%post` 里禁用（见 `docs/cinnamon-customization.md` 第 5 步）。

## 10. 排查建议

- **弹 `Unable to contact settings server`**：确认 `dbus-x11` 已装、session bus 已启用。
- **弹 `XFCE PolicyKit Agent`**：`polkit`/`xfce-polkit` 已装时，先查 `/usr/lib64/security/pam_systemd.so` 是否存在；缺失（`systemd-pam` 未装）会让登录会话不注册到 `systemd-logind`，`xfce-polkit` 取不到 subject 而弹空白错误框，执行 `dnf -y install systemd-pam` 后重打包即可。
- **面板没有网络图标**：确认已装 `network-manager-applet`（`nm-applet`）并启用 `NetworkManager.service`，Xfce 面板需添加 `Status Tray Plugin`（通知区）来显示托盘图标；编辑连接用 `nm-connection-editor`。
- **界面语言不对**：确认 `langpacks-zh_CN` 安装时未禁用弱依赖，`/etc/locale.conf` 内容正确。
- **ISO 没生效**：改动在 rootfs 里，必须重新执行 `make iso`；CI 上需提交推送后重跑 workflow。
