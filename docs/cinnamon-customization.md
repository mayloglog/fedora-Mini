# 肉桂（Cinnamon）桌面定制指南

本文记录在 `minimal.ks` + `dnf --installroot` 构建的 rootfs 上安装**完整肉桂桌面**的流程和注意事项，供基于 `make chroot` → 定制 → `make iso` 工作流的定制者参考。XFCE 最小化安装的踩坑见 `docs/xfce-customization.md`；CI 端到端实现见 `test/test-cinnamon-build.sh`（只显式安装肉桂 `.desktop` 条目对应的包，dnf 依赖允许安装）。

## 示例安装流程（进入 chroot 后直接粘贴运行）

前置条件：已执行 `make chroot` 生成 `new_building_os`，并在宿主机恢复 chroot 的 DNS：

```bash
sudo cp -L /etc/resolv.conf new_building_os/etc/resolv.conf
```

`fedora` 账号由 `mods/03-live-account-mod` 在 `make chroot` 阶段创建（空密码、wheel 组免密 sudo）。若你的 rootfs 没有该账号，先按 `docs/xfce-customization.md` 第 6 节创建并配置 PAM。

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

# 4. LightDM 自动登录（依赖空密码的 fedora 账号）
groupadd -f autologin
id fedora >/dev/null 2>&1 && usermod -aG autologin fedora
mkdir -p /etc/lightdm/lightdm.conf.d
cat > /etc/lightdm/lightdm.conf.d/50-autologin.conf <<'EOF'
[Seat:*]
autologin-user=fedora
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

## 注意事项

- **完整环境，不要最小化**：用 `@cinnamon-desktop-environment` 环境组，不要用 `@^xfce-desktop` 那种最小组，也不要加 `install_weak_deps=False`。完整组靠弱依赖拉入 slick-greeter、应用和翻译；禁用弱依赖会装出残缺桌面。
- **不需要额外的 PolicyKit 代理**：`cinnamon` 包自身提供 `PolicyKit-authentication-agent application()`，不用装 `xfce-polkit`。但 `polkit.service` 仍需显式 `systemctl enable`——`dnf --installroot` 不应用 systemd presets。
- **显示管理器**：用 `systemctl enable --force lightdm.service`，因为 display manager 共享 `display-manager.service` 别名，强制启用可避免与已有 DM 冲突。
- **多桌面共存**：若 rootfs 里同时装了 XFCE 等环境，autologin 配置中的 `autologin-session=cinnamon` 保证进肉桂会话；LightDM 登录界面也可手动选会话。
- **会话选择**：肉桂默认 X11 会话 `cinnamon.desktop`；显卡驱动异常时可在登录界面选 `cinnamon2d`（软件渲染）会话排查。Wayland 会话仍属实验性质。
- **共享的 rootfs/ISO 修复**：账号/PAM/nullok、getty、介质校验、Lorax 模板等修复对肉桂同样适用，见 `docs/xfce-customization.md` 第 6、7 节。
- **语言包**：Fedora 安装 `langpacks-zh_CN` 时自动生成 locale，不需要 `locale-gen`（Debian 命令）；但安装时不要禁用弱依赖，否则翻译包拉不进来。
- **重新生成 ISO**：改动都在 rootfs 里，必须重新执行 `make iso`；CI 上需提交推送后重跑 workflow。
