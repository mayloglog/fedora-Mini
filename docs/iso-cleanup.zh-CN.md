# ISO 打包前清理清单

> 目标：让 `make iso` 生成的 squashfs / ISO 干净整洁，不带构建残留、宿主缓存与无用大文件。
> 清理分两档：**日常清理**（`make chroot` 里装包/改配置之后，见「日常清理命令」）与**打包前深度清理**（下方「推荐：在 chroot 内执行」或宿主侧第 1–5 组，两者等价、任选其一）。
> 执行方式按你的定制入口三选一：**`make chroot` 会话**用「推荐：在 chroot 内执行」；**Cubic chroot 会话**用「在 Cubic chroot 中清理（实测清单）」（命令根就是 `/`，与 Cubic 会话一致）；**宿主侧直接操作**用第 1–5 组（假设你的工程路径为 `/mnt/D/fedora-Mini/`，请按实际替换）。
> 建议时机：执行 `make iso` 之前；chroot 版可在 `make chroot` 会话里清理完直接 `exit`。
> 下面每条命令独立可执行，按需要整段复制；**本文只列命令，不会自动执行删除**。

## 构建脚本已自动做的清理

`build.sh` 在每次 `make` / `make iso` 里已经会自动处理一部分内容，**无需重复手动执行**：

- `cleanup_live_image()`：清空 `new_building_os/var/log/`、`new_building_os/tmp/`，删除 `/root/.bash_history`、`/root/.config/mimeapps.list`、`/root/.cache`、SSH 主机密钥 `/etc/ssh/ssh_host_*_key*`、`/etc/resolv.conf`、`/etc/localtime`；删除前会把 `var/cache/dnf` 里的 `.rpm` 安全复制到 `dnf-cache/`。
- `mods/04-ssh-mod/install.sh`：按 `ENABLE_SSH`（默认 0）决定是否安装 openssh-server、启用 `sshd.service` 并设置 root/root；关闭时会禁用 sshd 并清空 root 密码，保证复用旧 rootfs 时开关仍生效。
- `mods/85-cleanup-mod/install.sh`：清空 `/etc/machine-id` 与 `/var/lib/dbus/machine-id`，启用 `getty@tty1.service` 与 `serial-getty@ttyS0.service`（sshd 已交由 mod 04 按开关处理）。
- `rebuild_dracut_initrd_from_rootfs()`：从最终 rootfs 重建 `/boot/initramfs-<内核版本>.img`、按需要补建 `/boot/vmlinuz-<内核版本>`、恢复 lorax 所需的签名 `gcd*.efi`，并重写 `/etc/dracut.conf.d/99-fedora-live.conf`（含虚拟机存储驱动白名单）。

但 `make chroot` 里的后续 `dnf install` 会重新产生日志、缓存与 `machine-id`，而 `/root/mods`（构建脚本副本）与文档、语言包等大体积内容不会被自动删除。因此准备发布最终 ISO 时，仍建议按下面手动清理。

## 日常清理命令（平时更新维护后，可反复执行）

适用场景：在 `make chroot` 里执行过 `dnf install` / `dnf upgrade`、增删软件包、修改配置之后，准备再次 `make iso` 之前；也适合每次维护后顺手清理。**只清缓存、日志与交互残留，不删文档 / 开发头文件 / 语言包 / 固件，也不删 dnf 仓库元数据**，因此清完仍可继续 `dnf install`，无需先 `dnf makecache`。

进入方式（假设你的远程工程目录为 `/mnt/D/fedora-Mini/`）：

```bash
make chroot #进入 rootfs；退出时自动卸载 /dev /proc /sys /run 与 RPM 缓存 bind mount
```

在 chroot 内的 root shell 中执行：

```bash
# 1) 清 dnf 下载的包缓存：仅当 /var/cache/dnf 不是宿主 bind mount 时才执行
#    默认 KEEP_DOWNLOADED_RPMS=1 时它是 dnf-cache/ 的 bind mount，必须跳过，
#    否则会直接删掉宿主机的持久化 RPM 缓存
mountpoint -q /var/cache/dnf || dnf clean packages #只清已安装包的 .rpm 缓存，保留仓库元数据
# 2) 清构建/交互残留与日志（/root/mods 是 build.sh 复制进来的构建脚本副本，含 args.sh）
rm -rf /root/mods /root/dracut-rebuild /root/.cache /root/.ssh
rm -f /root/.bash_history /root/.config/mimeapps.list
find /var/log -mindepth 1 -delete
find /tmp /var/tmp -mindepth 1 -delete 2>/dev/null || true
# 3) 清可重建的运行时缓存（不要碰 /var/cache/dnf）
find / -path /var/cache/dnf -prune -o -path /proc -prune -o -path /sys -prune -o -path /dev -prune -o -path /run -prune -o -type d -name __pycache__ -prune -exec rm -rf {} +
rm -rf /var/cache/fontconfig /var/cache/ldconfig
# 4) 重建过/etc/resolv.conf 或生成了 SSH 主机密钥时可清掉（构建脚本也会处理）
rm -f /etc/resolv.conf /etc/localtime
rm -f /etc/ssh/ssh_host_*_key /etc/ssh/ssh_host_*_key.pub
# 5) 清空固定 machine-id，避免所有 Live 实例共用同一 ID（清空而非删除）
: > /etc/machine-id
: > /var/lib/dbus/machine-id
```

> 准备发布最终 ISO 时，再执行下方「打包前深度清理」进一步缩小体积。
> 宿主侧直接操作 `new_building_os/` 时，把上面所有绝对路径前加 `new_building_os` 即可（例如 `/var/cache/dnf` → `new_building_os/var/cache/dnf`，`mountpoint -q` 同样适用）；绝对不能删的路径见「绝对不要删」。

## 推荐：在 chroot 内执行（更安全）

chroot 的根就是 `new_building_os/`，命令里全部使用 `/boot`、`/usr/share` 等绝对路径，**即使漏写前缀也删不到宿主系统**（宿主侧若漏写 `new_building_os/` 会真删宿主目录）。另外 chroot 内只需按绝对路径操作，不必反复拼接 `new_building_os/`。

进入方式（假设你的远程工程目录为 `/mnt/D/fedora-Mini/`）：

```bash
make chroot #进入 rootfs；退出时自动卸载 /dev /proc /sys /run 与 RPM 缓存 bind mount
```

先确认 rootfs 里实际的内核版本（**chroot 内 `uname -r` 返回的是宿主内核，不能用来拼 `/boot` 文件名**）：

```bash
ls -1 /lib/modules #例如 6.14.0-100.fc41.x86_64；多内核并存时请手动指定 ISO 实际使用的版本
```

在 chroot 内的 root shell 中执行下面几组：

```bash
kver=$(find /lib/modules -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort -V | tail -1) #多内核并存时改为手动赋值，例如 kver=6.14.0-100.fc41.x86_64
# 1) 构建与交互残留
find /boot -maxdepth 1 -type f -name 'initramfs-*.img' ! -name "initramfs-$kver.img" -delete #只删非当前内核的 initrd；make iso 会按最终内核重建 initramfs-<kver>.img
rm -rf /root/mods #build.sh 复制进来的构建脚本副本（含 args.sh，可能带自定义仓库信息），Live 内用不到
rm -rf /root/dracut-rebuild /root/.cache /root/.ssh /root/mirror-rank #临时目录，若残留可删
rm -f /root/.bash_history /root/.config/mimeapps.list
find /var/log -mindepth 1 -delete #dnf/系统装包日志，会带出构建历史
find /tmp /var/tmp -mindepth 1 -delete 2>/dev/null || true
rm -f /etc/resolv.conf /etc/localtime #构建期从宿主复制，Live 启动会重新生成
rm -f /etc/ssh/ssh_host_*_key /etc/ssh/ssh_host_*_key.pub
: > /etc/machine-id
: > /var/lib/dbus/machine-id
# 2) dnf 缓存（仅在非 bind mount 时可全清；bind mount 时务必跳过！）
mountpoint -q /var/cache/dnf || dnf clean all #清 .rpm 与仓库元数据；清后若要继续 dnf install，须先 dnf makecache
# 3) 可重建缓存
find / -path /var/cache/dnf -prune -o -type d -name __pycache__ -prune -exec rm -rf {} + #必须排除 /var/cache/dnf（宿主包缓存 bind mount）
rm -rf /var/cache/fontconfig /var/cache/ldconfig
# 4) 文档与开发文件（不影响桌面运行）
rm -rf /usr/share/doc /usr/share/man /usr/share/info /usr/share/help /usr/share/gtk-doc
rm -rf /usr/include /usr/lib/gcc /usr/share/gir-1.0
# 5) 本地化（体积大头，按需；精简后非中英文 locale 下部分程序会缺翻译）
find /usr/share/locale -mindepth 1 -maxdepth 1 -type d ! -name 'en*' ! -name 'zh*' ! -name 'C' -exec rm -rf {} +
# 6) 大体积固件（按需自查后删，不要整目录删除）
find /usr/lib/firmware -type f -size +10M -printf '%s %p\n' | sort -rn | head -20
```

> 宿主侧第 5 组的工程目录中间产物在 `new_building_os/` 之外、chroot 内不可见，仍需退出 chroot 后在宿主侧执行。
> `/var/cache/dnf` 是宿主 `dnf-cache/` 的 bind mount，**即使在 chroot 内也绝不能删**；同样不要盲删 `/usr/share/icons`（桌面图标主题依赖）。

## 在 Cubic chroot 中清理（实测清单）

如果你是用 Cubic-fedora 打开生成的 ISO 再定制（而不是 `make chroot`），Cubic 的 chroot 里 `/` 就是定制根目录，下面命令可直接逐条手动执行，**不需要也不应该加宿主侧前缀**。Cubic 自己管理 `/dev /proc /sys /run` 挂载，不要卸载或删除这些挂载点；会话期间也不要动宿主上的 Cubic 工作目录（`source-disk/`、`custom-disk/`、`partition-*.img` 与 `.#custom-root.lck`）。

以下体积来自一次 Fedora 45 桌面定制 root 的实测（总计 1.8G：`/usr` 1.7G、`/boot` 110M、`/var` 仅 764K），按收益从大到小排列：

### 1. 多语言 emoji 词典（145M → 7M，最安全的大头）

`ibus` 自带 164 个 `emoji-<语言>.dict`，绝大多数语言用不到；只保留中英文与 Unicode 词典即可：

```bash
# 先看一眼将删除的文件数（只读）
find /usr/share/ibus/dicts -maxdepth 1 -type f -name 'emoji-*.dict' \
  ! -name 'emoji-zh*' ! -name 'emoji-en*' | wc -l
# 确认后删除：保留 emoji-zh*、emoji-en* 与 unicode-*.dict（合计约 7M，可省约 138M）
find /usr/share/ibus/dicts -maxdepth 1 -type f -name 'emoji-*.dict' \
  ! -name 'emoji-zh*' ! -name 'emoji-en*' -delete
```

### 2. 旧内核（多内核并存时约 216M）

实测中 `/lib/modules` 同时存在两代内核（各 184M），`/boot` 只生成了当前内核的 `initramfs`；旧内核的 `vmlinuz` 19M + `System.map` 13M + `config` 297K + 模块目录 184M 合计约 **216M**。先做只读核对：

```bash
ls -1 /lib/modules #确认哪个是 ISO 要启动的内核
ls -lah /boot
rpm -qa 'kernel*' | sort #查看已装内核包，便于用包管理器移除
cat /boot/loader/entries/*.conf 2>/dev/null || true #确认默认启动项不引用旧内核
```

**优先用包管理器移除旧内核**（避免 rpm 数据库与实际文件不一致）：

```bash
old_kver=7.3.8-300.fc45.x86_64 #按上一步确认的旧内核版本修改，且必须与当前保留的内核不同
dnf remove "kernel-core-$old_kver" "kernel-modules-$old_kver" "kernel-modules-core-$old_kver"
```

若确定不再用包管理维护这些内核包，也可按显式版本手动清理（**务必先确认当前 ISO 使用哪一个内核**；Cubic chroot 内 `uname -r` 返回的是宿主内核，不能用来拼 `/boot` 文件名）：

```bash
kver=$(find /lib/modules -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort -V | tail -1) #多内核并存时改为手动赋值
echo "保留内核: $kver"
old_kver=7.3.8-300.fc45.x86_64 #按上一步确认的旧内核版本修改，确保与 $kver 不同
find /boot -maxdepth 1 -type f \( -name "vmlinuz-$old_kver" -o -name "System.map-$old_kver" -o -name "config-$old_kver" -o -name ".vmlinuz-$old_kver.hmac" -o -name "symvers-$old_kver.xz" \) -delete
rm -rf "/lib/modules/$old_kver"
```

### 3. `/root` 与日常残留（Cubic 里是 root shell，可直接核对）

```bash
ls -la /root #重点看 /root/mods（build.sh 复制的构建脚本副本，含 args.sh）、/root/.cache、/root/.bash_history
rm -rf /root/mods /root/dracut-rebuild /root/.cache /root/.ssh /root/mirror-rank
rm -f /root/.bash_history /root/.config/mimeapps.list
find /var/log -mindepth 1 -delete
find /tmp /var/tmp -mindepth 1 -delete 2>/dev/null || true
rm -f /etc/resolv.conf /etc/localtime
rm -f /etc/ssh/ssh_host_*_key /etc/ssh/ssh_host_*_key.pub
: > /etc/machine-id
: > /var/lib/dbus/machine-id
mountpoint -q /var/cache/dnf || dnf clean all #有 bind mount 时必须跳过；清后继续装包需先 dnf makecache
```

### 4. 按需精简与不可盲删的大头

- `/usr/share/fonts` 实测 163M：`google-noto-serif-cjk-vf-fonts` 55M、`google-noto-sans-mono-cjk-vf-fonts` 31M、`google-noto` 44M、无衬线 CJK 31M。中文桌面至少保留一套 CJK 字体。
- `/usr/share/icons` 45M：桌面图标主题依赖，**不要盲删**。
- `/usr/share/locale` 实测仅 11M / 18 个目录，已是 `en*` + `zh*` 白名单，**无需再清**。
- `/usr/share/doc`、`/usr/share/man`、`/usr/include`、`/usr/lib/gcc`、`__pycache__` 在最小底座上可能不存在，先 `ls` 再决定。
- 不可盲删的大头：`libLLVM.so.23.1` 146M、`libgallium` 54M、`rpmdb.sqlite` 40M、`libpinyin` 37M、`libicudata` 31M、`/usr/lib/locale` 23M，均为图形栈、RPM 数据库与中文输入依赖。

> **Cubic 场景特别提醒**：`/etc/dracut.conf.d/99-fedora-live.conf` 若只有 `hostonly="no"` + `add_dracutmodules+=" dmsquash-live "`（约 51 字节），说明缺少虚拟机存储驱动白名单；不需要在 Cubic 里手改，`make iso` 的 `rebuild_dracut_initrd_from_rootfs()` 会重写补齐，但**不要删除该文件**。

> **宿主侧直接执行（备选）**：以下第 1–5 组覆盖上面 chroot 版的清理内容，并额外包含第 5 组工程目录中间产物；与 chroot 版任选其一，勿混用。

## 1. 构建与交互残留（推荐全清）

把 `new_building_os/` 作为前缀（假设工程目录为 `/mnt/D/fedora-Mini/`）：

```bash
kver=$(find new_building_os/lib/modules -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort -V | tail -1)
find new_building_os/boot -maxdepth 1 -type f -name 'initramfs-*.img' ! -name "initramfs-$kver.img" -delete #只删非当前内核的 initrd；make iso 会重建当前内核的 initrd
rm -rf new_building_os/root/mods new_building_os/root/dracut-rebuild new_building_os/root/.cache new_building_os/root/.ssh
rm -f new_building_os/root/.bash_history new_building_os/root/.config/mimeapps.list
find new_building_os/var/log -mindepth 1 -delete
find new_building_os/tmp new_building_os/var/tmp -mindepth 1 -delete 2>/dev/null || true
rm -f new_building_os/etc/resolv.conf new_building_os/etc/localtime
rm -f new_building_os/etc/ssh/ssh_host_*_key new_building_os/etc/ssh/ssh_host_*_key.pub
: > new_building_os/etc/machine-id
: > new_building_os/var/lib/dbus/machine-id
```

> 多内核并存时，把 `kver` 直接设为 ISO 实际使用的内核版本，不要用 `sort -V | tail -1` 猜。

## 2. 缓存与字节码（推荐清理）

```bash
# 仅在 new_building_os/var/cache/dnf 不是 bind mount 时执行，否则会删掉宿主 dnf-cache/
mountpoint -q new_building_os/var/cache/dnf || sudo dnf --installroot="$PWD/new_building_os" clean all
find new_building_os -path new_building_os/var/cache/dnf -prune -o -type d -name __pycache__ -prune -exec rm -rf {} +
rm -rf new_building_os/var/cache/fontconfig new_building_os/var/cache/ldconfig
```

## 3. 文档与开发文件（按需清理，不影响桌面运行）

```bash
rm -rf new_building_os/usr/share/doc new_building_os/usr/share/man new_building_os/usr/share/info
rm -rf new_building_os/usr/share/help new_building_os/usr/share/gtk-doc
rm -rf new_building_os/usr/include new_building_os/usr/lib/gcc new_building_os/usr/share/gir-1.0
```

## 4. 本地化与固件（体积大头，谨慎按需）

```bash
find new_building_os/usr/share/locale -mindepth 1 -maxdepth 1 -type d ! -name 'en*' ! -name 'zh*' ! -name 'C' -exec rm -rf {} +
find new_building_os/usr/lib/firmware -type f -size +10M -printf '%s %p\n' | sort -rn | head -20 #先查看再按实际显卡/无线设备决定是否删除具体固件文件
```

## 5. 工程目录中间产物（不在 ISO 内，仅为释放磁盘）

```bash
rm -rf image fsimg lmc-result lorax-templates #下次构建时 build.sh 会自动重建
rm -f ./*.iso #根目录下的旧 ISO（正式产物在 dist/）
```

> `dnf-cache/` 是本地 RPM 包缓存，删了下次构建要重新下载，**建议保留**。
> `make clean`（`clean_all.sh`）会先卸载残留挂载、把 `.rpm` 保存到 `dnf-cache/`，再删除 `new_building_os/`、`image/`、`fsimg/`、`lorax-templates/` 与根目录 `*.iso`；它**不删除 `lmc-result/` 和 `dist/` 里已生成的 ISO**，需要清旧产物时按上面第 5 组手动处理。

## 绝对不要删

> 表中 `new_building_os/` 前缀在 chroot 内去掉即为对应路径（如 `/var/cache/dnf/`）。

| 路径 | 原因 |
|---|---|
| `new_building_os/var/cache/dnf/` | 宿主 `dnf-cache/` 的 bind mount（`KEEP_DOWNLOADED_RPMS=1` 时），删了等于删宿主持久化包缓存；`dnf clean all` 同样要跳过 |
| `new_building_os/boot/vmlinuz-*` | lorax `findkernels` 用来定位内核；`build.sh` 虽能从 `/lib/modules/<kver>/vmlinuz` 补建，但不要盲删 |
| `new_building_os/boot/initramfs-<kver>.img` | `make iso` 会按最终 rootfs 重建它，但旧 initrd 清理要用白名单，不要 `rm -f /boot/initramfs-*.img` |
| `new_building_os/lib/modules/<kver>/` | 内核模块目录，dracut 重建 initrd 与虚拟机存储驱动筛选都依赖它 |
| `new_building_os/etc/dracut.conf.d/99-fedora-live.conf` | `hostonly="no"`、`dmsquash-live` 与虚拟机存储驱动白名单，删除会破坏 Live initrd 构建 |
| `new_building_os/etc/skel/` 与 `new_building_os/usr/local/sbin/create-live-user` | `liveuser` 开机创建与个性化配置的来源；删掉会导致 `/etc/skel` 定制失效 |
| `new_building_os/{dev,proc,sys,run}` 挂载点本身 | 先退出 chroot 让 `unmount_live_root` 卸载，不要直接删目录 |

> 内核升级说明：`build.sh` 从 `/lib/modules/$kernel_version` 推导 `$kernel_version`，并在 `rebuild_dracut_initrd_from_rootfs()` 里用 `dracut -f --kver "$kernel_version" /boot/initramfs-$kernel_version.img` 重建 initrd。清理旧 initrd 请用上面的动态白名单命令，升级内核后不用改命令；旧内核的 `/boot/vmlinuz-*` 与 `/usr/lib/modules/<kver>` 也不宜盲删。

## 效果预估（按宿主侧第 1–5 组编号）

- 只做第 1 组：去掉构建机日志、`/root/mods` 脚本副本与固定 machine-id，ISO 内不再残留宿主构建信息。
- 加上第 2、3 组：去掉 Python 字节码与软件包文档/开发头文件，压缩后通常可省下明显体积（具体取决于装了哪些桌面与开发工具）。
- 再做第 4 组 locale 与固件精简：可进一步缩小 ISO，但会牺牲非中英文语言支持与部分硬件固件，请按需取舍。
