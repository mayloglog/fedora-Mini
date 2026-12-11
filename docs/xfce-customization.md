# XFCE 定制踩坑指南

本文记录在 `minimal.ks` + `dnf --installroot` 构建的 rootfs 上安装 XFCE 时遇到的坑，供基于 `make chroot` → 定制 → `make iso` 工作流的定制者参考。CI 的端到端实现见 `test/test-xfce-build.sh`。

## 示例安装流程（进入 chroot 后直接粘贴运行）

前置条件：已执行 `make chroot` 生成 `new_building_os`，并在宿主机恢复 chroot 的 DNS（见第 8 节）。`liveuser` 账号**不在构建时创建**，而是由 `mods/03-live-account-mod` 安装的 `create-live-user.service` 在开机时创建（详见第 6 节），因此 chroot 里看不到它是正常的。

进入 chroot 后，把下面整段粘贴执行：

```bash
set -e

# 1. 安装 XFCE 组件：核心组 + 显示管理器 + X server + D-Bus/PolicyKit + 系统信息工具
dnf -y install --setopt=install_weak_deps=False \
    @^xfce-desktop lightdm xorg-x11-server-Xorg \
    dbus-x11 dbus-daemon dbus-tools polkit xfce-polkit \
    xfce4-taskmanager hardinfo2 \
    || dnf -y install --setopt=install_weak_deps=False \
        xfce4-session xfwm4 xfce4-panel xfdesktop xfce4-settings \
        thunar xfce4-terminal xfce4-appfinder \
        lightdm xorg-x11-server-Xorg \
        dbus-x11 dbus-daemon dbus-tools polkit xfce-polkit \
        xfce4-taskmanager hardinfo2

# 2. 启用 systemd 单元（--installroot 不应用 presets）
systemctl enable dbus.socket dbus-daemon.service polkit.service lightdm.service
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
    dbus-x11 dbus-daemon dbus-tools polkit xfce-polkit \
    xfce4-taskmanager hardinfo2
```

| 包 | 作用 | 缺失时的症状 |
| --- | --- | --- |
| `lightdm` | 显示管理器 | 无法到图形登录界面 |
| `xorg-x11-server-Xorg` | X server | 桌面起不来 |
| `dbus-x11` | 提供 `dbus-launch` | 弹窗 `Unable to contact settings server: Failed to execute child process "dbus-launch"` |
| `dbus-daemon` / `dbus-tools` | 会话/系统总线及工具 | 同上，xfconfd、设置服务无法连总线 |
| `polkit` | polkitd 守护进程 | 授权请求没人处理 |
| `xfce-polkit` | XFCE 认证代理 | 登录后弹 `XFCE PolicyKit Agent` 错误框（`polkit_agent_listener_register` 失败） |
| `xfce4-taskmanager` | 系统监视器 | 无任务管理器 |
| `hardinfo2` | 系统信息程序 | 无系统信息查看器 |

## 3. systemd presets 不生效，需要手动 enable

```bash
systemctl enable dbus.socket dbus-daemon.service polkit.service
systemctl --global enable dbus.socket dbus-daemon.service
systemctl enable lightdm.service
```

`--global` 作用于所有用户级 unit（session bus），只做 `systemctl enable` 不会启用用户态单元。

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

## 9. 排查建议

- **弹 `Unable to contact settings server`**：确认 `dbus-x11` 已装、session bus 已启用。
- **弹 `XFCE PolicyKit Agent`**：`polkit.service` 未启用或 `polkit` 未安装，导致 agent 无法向 polkitd 注册。
- **界面语言不对**：确认 `langpacks-zh_CN` 安装时未禁用弱依赖，`/etc/locale.conf` 内容正确。
- **ISO 没生效**：改动在 rootfs 里，必须重新执行 `make iso`；CI 上需提交推送后重跑 workflow。
