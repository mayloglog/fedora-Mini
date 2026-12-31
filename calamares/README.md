# fedora-Mini Calamares 安装器（实现）

这是 fedora-Mini 的 GUI 安装器实现（Calamares 配置 + 辅助脚本），参考
`arch-mini/calamares/`，采用**路线甲：解包 ISO 内的 Live rootfs 到目标盘**，
完整保留你在 ISO 中做的桌面、`/etc/skel`、中文等定制。

在 chroot 阶段把 `calamares/` 文件夹放进 chroot，运行 `install.sh` 即可为
ISO 添加一个名为 **Install Linux** 的安装器入口（不依赖 Anaconda 的 Storage
D-Bus 栈，装完会自动卸载安装器本体）。

- 完整打包与使用步骤：[docs/calamares-installer.zh-CN.md](../docs/calamares-installer.zh-CN.md)
- 相关踩坑记录：[docs/PITFALLS.zh-CN.md](../docs/PITFALLS.zh-CN.md)

## 与 arch-mini 版的关键差异

| 项目 | arch-mini | fedora-Mini |
| --- | --- | --- |
| ISO 根路径 | `/arch/x86_64/airootfs.sfs`（单层 squashfs） | **`/LiveOS/squashfs.img`**（内嵌 `LiveOS/rootfs.img` ext4） |
| 解包方式 | Calamares `unpackfs` 模块 | `calamares-before` 挂载两层镜像后 `rsync -aHAX` 到 `${ROOT}` |
| initramfs | 去 `mkinitcpio.conf` 的 `archiso` hook，重建 | 去 dracut 的 `dmsquash-live`，按 `/lib/modules/<kver>` 重建 |
| 引导器 | `grub-install` / `grub-mkconfig` | `grub2-install` / `grub2-mkconfig`（aarch64 用 `aarch64-efi` + `BOOTAA64.EFI`） |
| Live 服务 | `create-liveuser.service` | `create-live-user.service` + `10-liveuser-live` + `50-autologin.conf` |
| PAM 加固 | 全 `/etc/pam.d` 去 `nullok` | `sed -i --follow-symlinks` 去 authselect 生成栈的 `nullok` |
| 卸载安装器 | `pacman -R calamares kpmcore` | `dnf -y remove calamares kpmcore` |

## 文件

| 文件 | 装到 rootfs 的位置 | 作用 |
| --- | --- | --- |
| `settings.conf` | `/etc/calamares/settings.conf` | 模块序列、两个 shellprocess 实例、branding 指向 |
| `modules/*.conf` | `/etc/calamares/modules/` | 欢迎页指引、分区、用户、locale、前后脚本 |
| `branding/fedora-mini/` | `/etc/calamares/branding/fedora-mini/` | 品牌文案与 `icon.svg`（缺失 `productIcon` 会触发 Qt 断言） |
| `scripts/calamares-before` | `/usr/local/bin/calamares-before` | Live 环境准备：解 `/LiveOS/squashfs.img` 并同步 rootfs（绝不停显示管理器） |
| `scripts/calamares-final` | `/usr/local/bin/calamares-final` | 目标系统收尾：dracut、GRUB2、安全加固、卸载安装器 |
| `install.sh` | 不安装（一次性工具） | 把上面这些装进 rootfs |

## 快速使用

```bash
# 交互式：进入 make chroot 后
bash /root/calamares-bundle/install.sh
exit
make iso

# 非交互式：宿主机直接对 rootfs 操作
sudo bash calamares/install.sh <你的rootfs目录>
bash ./build.sh --iso
```

在 Live 系统里直接预览 GUI：`sudo bash install.sh --live`（重启即失效）。

> 本目录为新移植实现，**尚未完成真实装盘全流程实测**；请在测试机上按
> `docs/calamares-installer.zh-CN.md` 第 5 节逐项验收。
