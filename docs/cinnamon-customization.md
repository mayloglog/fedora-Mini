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

## 注意事项

- **完整环境组路径不要最小化**：走上面的完整安装流程时用 `@cinnamon-desktop-environment` 环境组，不要用 `@^xfce-desktop` 那种最小组，也不要加 `install_weak_deps=False`；完整组靠弱依赖拉入 slick-greeter、应用和翻译。排查问题时才改用「最小化安装」小节的最小集合，两条路径都保留 dnf 默认弱依赖。
- **不需要额外的 PolicyKit 代理**：`cinnamon` 包自身提供 `PolicyKit-authentication-agent application()`，不用装 `xfce-polkit`。但 `polkit.service` 仍需显式 `systemctl enable`——`dnf --installroot` 不应用 systemd presets。
- **显示管理器**：用 `systemctl enable --force lightdm.service`，因为 display manager 共享 `display-manager.service` 别名，强制启用可避免与已有 DM 冲突。
- **多桌面共存**：若 rootfs 里同时装了 XFCE 等环境，autologin 配置中的 `autologin-session=cinnamon` 保证进肉桂会话；LightDM 登录界面也可手动选会话。
- **会话选择**：肉桂默认 X11 会话 `cinnamon.desktop`；显卡驱动异常时可在登录界面选 `cinnamon2d`（软件渲染）会话排查。Wayland 会话仍属实验性质。
- **共享的 rootfs/ISO 修复**：账号/PAM/nullok、getty、介质校验、Lorax 模板等修复对肉桂同样适用，见 `docs/xfce-customization.md` 第 6、7 节。
- **语言包**：Fedora 安装 `langpacks-zh_CN` 时自动生成 locale，不需要 `locale-gen`（Debian 命令）；但安装时不要禁用弱依赖，否则翻译包拉不进来。
- **重新生成 ISO**：改动都在 rootfs 里，必须重新执行 `make iso`；CI 上需提交推送后重跑 workflow。
