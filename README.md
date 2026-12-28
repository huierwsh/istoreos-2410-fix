# iStoreOS 24.10 漏洞修复包

为 **iStoreOS 24.10（= OpenWrt 24.10，已 EOL）** 的 x86_64 / opkg 设备提供官方分支已不发的安全修复包。仓库自包含：三个包都由本仓库的 GitHub Actions 从官方源码编译，不依赖任何其他仓库。

## 包里有什么

| 包 | 版本 | 修的是什么 |
|---|---|---|
| `uhttpd` | 2026.11.05~93b05e0b-r7 | GHSA-788h-w5m4-j5xv（CVSS 9.8）`/ubus list` 未认证堆溢出 → root 命令执行 |
| `uhttpd-mod-ubus` | 2026.11.05~93b05e0b-r7 | 同上，漏洞代码就在这个插件的 `.so` 里 |
| `dnsmasq-full` | 2.93-r10 | 25.12.7 的 dnsmasq 安全回移（CVE-2026-93007/93008/93006、DNSSEC 系列 CVE-2026-149676（9.2）等），共 54 个补丁 |

下载：https://github.com/huierwsh/istoreos-2410-fix/releases/latest

校验（sha256）：

```
6155a402b8dee4c7424264dee64f78e2fa0f1090cd2041218ab91edb8707eb66  uhttpd_2026.11.05.93b05e0b-r7_x86_64.ipk
34ae7d03ad0ea20a0c3148f31a0b7ce933c6258e6a73db8396f75a0b82bbcd51  uhttpd-mod-ubus_2026.11.05.93b05e0b-r7_x86_64.ipk
5337af655aec36981a3f233ac3eb1a335165e8bf50d8d54362f01c5783dff8f0  dnsmasq-full_2.93-r10_x86_64.ipk
```

## 安装

```sh
# 备份（uhttpd）
mkdir -p /root/fix-bak
cp -a /usr/sbin/uhttpd /root/fix-bak/
cp -a /usr/lib/uhttpd_ubus.so /root/fix-bak/

# 备份（dnsmasq）
cp -a /usr/sbin/dnsmasq /root/fix-bak/dnsmasq.bin
cp -a /etc/config/dhcp /root/fix-bak/dhcp

# 安装（在 /tmp 下放入三个 ipk）
opkg install ./uhttpd_2026.11.05.93b05e0b-r7_x86_64.ipk ./uhttpd-mod-ubus_2026.11.05.93b05e0b-r7_x86_64.ipk
opkg install ./dnsmasq-full_2.93-r10_x86_64.ipk
/etc/init.d/dnsmasq restart
```

注意：dnsmasq-full 依赖 `libubus20250102` 和 `libnettle8`（你原装的 dnsmasq-full 2.93-r2 已带 dnssec，这两个应已存在）。

验证：

```sh
opkg list-installed | grep -E '^uhttpd|^dnsmasq'
# uhttpd - 2026.11.05~93b05e0b-r7
# uhttpd-mod-ubus - 2026.11.05~93b05e0b-r7
# dnsmasq-full - 2.93-r10
nslookup openwrt.org 127.0.0.1
```

## 回滚

```sh
# uhttpd
cp -a /root/fix-bak/uhttpd /usr/sbin/uhttpd
cp -a /root/fix-bak/uhttpd_ubus.so /usr/lib/uhttpd_ubus.so
/etc/init.d/uhttpd restart

# dnsmasq（断网时直接这句）
cp -a /root/fix-bak/dnsmasq.bin /usr/sbin/dnsmasq
/etc/init.d/dnsmasq restart
```

彻底退回旧版本：`opkg install --force-downgrade dnsmasq-full`（走官方源 2.93-r2）。

## 说明

- `uhttpd` 源码直接升到官方修复提交 `93b05e0b`，只删了与它冲突的 24.10 旧补丁。
- `dnsmasq-full` 用 25.12.7 的包（2.93 + 54 个安全/兼容补丁）在 24.10.8 SDK 上编，**保留 dnssec / dhcpv6 / auth / tftp / noid**（与官方 full 默认一致），关闭 ipset / nftset / conntrack 以免引入额外依赖。若你的 `/etc/config/dhcp` 里用了 `nftset` 或 `connmark`，不要装这个包。
- `/etc/config/dhcp` 已标为 conffile，升级不会覆盖你现有配置；装完直接 `restart` 即可。
- 包管理器仍是 opkg；不要把 25.12 的 `.apk` 包混进来。
- 24.10 已停止维护，长期还是建议迁到 25.12.7。

## 自己编

仓库 → Actions → `build-istoreos-2410-fix` → Run workflow。会依次跑 `ci/build-dnsmasq.sh`（dnsmasq-full）和 `ci/build-uhttpd.sh`（uhttpd + mod-ubus），后者把 uhttpd 源码钉到修复提交 `93b05e0b`。产物与两份日志（`build.log` / `build-uhttpd.log`）一起发到 Release。
