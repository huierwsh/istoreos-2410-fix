# iStoreOS 24.10 漏洞修复包

为 **iStoreOS 24.10（= OpenWrt 24.10，已 EOL）** 的 x86_64 / opkg 设备提供官方分支已不发的安全修复包。

## 包里有什么

| 包 | 版本 | 修的是什么 |
|---|---|---|
| `uhttpd` | 2026.11.05~93b05e0b-r7 | GHSA-788h-w5m4-j5xv（CVSS 9.8）`/ubus list` 未认证堆溢出 → root 命令执行 |
| `uhttpd-mod-ubus` | 2026.11.05~93b05e0b-r7 | 同上，漏洞代码就在这个插件的 `.so` 里 |
| `dnsmasq-full` | 2.93-r10 | 25.12.7 的 dnsmasq 安全回移（CVE-2026-93007/93008/93006、DNSSEC 系列 CVE-2026-149676（9.2）等） |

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

## 说明

- `uhttpd` 源码直接升到官方修复提交 `93b05e0b`，只删了与它冲突的 24.10 旧补丁。
- `dnsmasq-full` 用 25.12.7 的包（2.93 + 安全回移补丁）在 24.10.8 SDK 上编，**保留 dnssec / dhcpv6 / auth / tftp / noid**（与官方 full 默认一致），关闭 ipset / nftset / conntrack 以免引入额外依赖。若你的 `/etc/config/dhcp` 里用了 `nftset` 或 `connmark`，不要装这个包。
- 包管理器仍是 opkg；不要把 25.12 的 `.apk` 包混进来。
- 24.10 已停止维护，长期还是建议迁到 25.12.7。

## 自己编

仓库 → Actions → `build-istoreos-2410-fix` → Run workflow。产物在对应 Release 里，含 `build.log`。
