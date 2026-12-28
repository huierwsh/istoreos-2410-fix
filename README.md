# iStoreOS 24.10 漏洞修复包

为 **iStoreOS 24.10（= OpenWrt 24.10，已 EOL）** 的 x86_64 / opkg 设备提供官方分支已不发的安全修复包。仓库自包含：四个包都由本仓库的 GitHub Actions 从官方源码编译，不依赖任何其他仓库。

> 请用 **r2** 的包。`istoreos-2410-fix-r1` 里的 `dnsmasq-full 2.93-r10` 是用 mini-gmp 版 nettle 编的，在标准 24.10 系统上会报 `Error relocating ... mpz_init: symbol not found`，已废弃。r2 的 `2.93-r11` 修正为与设备一致的 GMP ABI（DT_NEEDED 走 libgmp.so.10）。

## 包里有什么

| 包 | 版本 | 修的是什么 |
|---|---|---|
| `uhttpd` | 2026.11.05~93b05e0b-r7 | GHSA-788h-w5m4-j5xv（CVSS 9.8）`/ubus list` 未认证堆溢出 → root 命令执行 |
| `uhttpd-mod-ubus` | 2026.11.05~93b05e0b-r7 | 同上，漏洞代码就在这个插件的 `.so` 里 |
| `dnsmasq-full` | 2.93-r11 | 25.12.7 的 dnsmasq 安全回移（CVE-2026-93007/93008/93006、DNSSEC 系列 CVE-2026-149676（9.2）等），共 54 个补丁 |
| `dropbear` | 2026.95-r2 | CVE-2026-146431（ECDSA 签名侧信道）等 25.12.7 的 dropbear 安全修 |

下载：https://github.com/huierwsh/istoreos-2410-fix/releases/tag/istoreos-2410-fix-r2

校验（sha256）：

```
6155a402b8dee4c7424264dee64f78e2fa0f1090cd2041218ab91edb8707eb66  uhttpd_2026.11.05.93b05e0b-r7_x86_64.ipk
34ae7d03ad0ea20a0c3148f31a0b7ce933c6258e6a73db8396f75a0b82bbcd51  uhttpd-mod-ubus_2026.11.05.93b05e0b-r7_x86_64.ipk
7efb8579df11b3ef59bf9ac93f206ad459b2419362b06ca33cb68a69e7ae516a  dnsmasq-full_2.93-r11_x86_64.ipk
4f35f1f1b3566d841246deb67d71f9bc5227d656592de29cc25a0e76093fac0f  dropbear_2026.95-r2_x86_64.ipk
```

## 动态依赖

`dnsmasq-full`：

```
libnettle.so.8  libhogweed.so.6  libgmp.so.10  libubox.so.20240329  libubus.so.20250102  libc
```

24.10.8 官方的 `libnettle8 3.9.1-r1` 就是 GMP 版（自带 libhogweed.so.6，并依赖 `libgmp10`），所以 dnsmasq 必须用非 mini-gmp 编、链接 `-lnettle -lhogweed -lgmp`，符号是 `__gmpz_*`。反之（mini-gmp）会出现裸 `mpz_*`，上机直接 relocation 失败——r1 就是这么翻车的。构建脚本里有 ABI 自检，不过就直接判 failure，不会发出去。

`dropbear`：

```
libc.so  libgcc_s.so.1
```

只依赖 musl libc 与 libgcc_s，24.10 系统上本来就有。

## 安装

```sh
# 备份（uhttpd）
mkdir -p /root/fix-bak
cp -a /usr/sbin/uhttpd /root/fix-bak/
cp -a /usr/lib/uhttpd_ubus.so /root/fix-bak/

# 备份（dnsmasq）
cp -a /usr/sbin/dnsmasq /root/fix-bak/dnsmasq.bin
cp -a /etc/config/dhcp /root/fix-bak/dhcp

# 安装（在 /tmp 下放入 ipk）
opkg install ./uhttpd_2026.11.05.93b05e0b-r7_x86_64.ipk ./uhttpd-mod-ubus_2026.11.05.93b05e0b-r7_x86_64.ipk
opkg install ./dnsmasq-full_2.93-r11_x86_64.ipk
/etc/init.d/dnsmasq restart
```

注意：dnsmasq-full 依赖 `libubus20250102` 和 `libnettle8`（后者自带 libhogweed 并依赖 `libgmp10`），这三样在标准 24.10 系统上都已存在。

### dropbear（会重启 sshd，先备份再装）

```sh
# 备份二进制、配置、主机密钥、init 脚本
B=/root/fix-bak/dropbear-$(date +%F); mkdir -p $B
cp -a /usr/sbin/dropbear  $B/
cp -a /etc/config/dropbear $B/
cp -a /etc/dropbear        $B/etc-dropbear
cp -a /etc/init.d/dropbear $B/init.d-dropbear

# 预检：单独跑一次，确认 ABI 能起来（不动现有服务）
mkdir -p /tmp/dbn && cd /tmp/dbn
rm -rf ./* && tar xzf /tmp/dropbear_2026.95-r2_x86_64.ipk && tar xzf data.tar.gz
chmod +x usr/sbin/dropbear && ./usr/sbin/dropbear -V     # 应输出 Dropbear v2026.95

# 安装（2026.95 > 2024.86 属正常升级，PKG_UPGRADE=1 不会触发 uci-defaults 重置配置）
cd /tmp && opkg install ./dropbear_2026.95-r2_x86_64.ipk

# 重启 + 自检
/etc/init.d/dropbear restart; sleep 2
ps | grep '[d]ropbear'; netstat -lntp | grep ':22'
```

失败时立刻回滚：

```sh
cp -a /root/fix-bak/dropbear-*/dropbear /usr/sbin/dropbear
cp -a /root/fix-bak/dropbear-*/init.d-dropbear /etc/init.d/dropbear
/etc/init.d/dropbear restart
```

包内会新增 `/usr/bin/dbclient`、`/usr/bin/dropbearkey` 两个软链，以及 `ssh` / `scp` / `ssh-keygen` 的 alternatives 软链（指向 `/usr/sbin/dropbear`）。若系统里已装 openssh-client，先 `ls -l /usr/bin/ssh /usr/bin/scp /usr/bin/ssh-keygen` 确认，避免替代关系打架。

`/etc/config/dropbear` 是 conffile，升级不会覆盖现有配置（默认配置会落到 `/etc/config/dropbear-opkg`）。注意本包**不会**自动关闭 `PasswordAuth`，密码登录策略仍由现有 `uci` 配置决定。

验证：

```sh
opkg list-installed | grep -E '^uhttpd|^dnsmasq|^dropbear'   # dropbear - 2026.95-r2
/etc/init.d/dnsmasq status
/etc/init.d/dropbear status
nslookup openwrt.org 127.0.0.1
logread | tail -20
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

# dropbear
cp -a /root/fix-bak/dropbear-*/dropbear /usr/sbin/dropbear
/etc/init.d/dropbear restart
```

彻底退回旧版本：`opkg install --force-downgrade dnsmasq-full`（走官方源 2.93-r2）；dropbear 同理可退回 `2024.86-r3`。

## 说明

- `uhttpd` 源码直接升到官方修复提交 `93b05e0b`，只删了与它冲突的 24.10 旧补丁。
- `dnsmasq-full` 用 25.12.7 的包（2.93 + 54 个安全/兼容补丁）在 24.10.8 SDK 上编，**保留 dnssec / dhcpv6 / auth / tftp / noid**，关闭 ipset / nftset / conntrack 以免引入额外依赖。若 `/etc/config/dhcp` 里用了 `nftset` 或 `connmark`，不要装这个包。
- `dropbear` 用 25.12.7 的包（2026.95-r2）在 24.10.8 SDK 上直接编过，保留 ECDSA / ED25519 / curve25519 / chacha20-poly1305 / sftp-server / scp。24.10 SDK 的 ipk 落在 `bin/targets/x86/64/packages/`（不是 `bin/packages/x86_64/base/`）。
- `/etc/config/dhcp`、`/etc/config/dropbear` 都是 conffile，升级不会覆盖现有配置。
- 包管理器仍是 opkg；不要把 25.12 的 `.apk` 包混进来。
- 24.10 已停止维护，长期还是建议迁到 25.12.7。

## 自己编

仓库 → Actions → `build-istoreos-2410-fix` → Run workflow。会依次跑 `ci/build-dnsmasq.sh`（dnsmasq-full，含 ABI 自检）、`ci/build-uhttpd.sh`（uhttpd + mod-ubus，源码钉到修复提交 `93b05e0b`）和 `ci/build-dropbear.sh`（dropbear 2026.95，含版本/NEEDED 自检），产物与三份日志一起发到 Release。
