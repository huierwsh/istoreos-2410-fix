#!/bin/bash
# 在 GitHub Actions 里编 dnsmasq-full（2.93 + 25.12.7 的全部补齐/安全补丁）
# 目标：iStoreOS 24.10.8 / x86_64 / opkg；只换二进制，不动 /etc/config/dhcp
set -o pipefail
LOG=build.log
RPT=report.md
: > $LOG
echo "构建中…" > $RPT
step() { echo "### $*" | tee -a $LOG; }
fail() { echo "FAILED: $1" | tee -a $LOG; { echo "**构建失败：$1**"; echo; echo '```'; tail -80 $LOG; echo '```'; } > $RPT; exit 1; }

step apt
sudo apt-get update -qq >>$LOG 2>&1 || fail "apt update"
sudo apt-get install -y -qq zstd build-essential rsync >>$LOG 2>&1 || fail "apt install"

step download-sdk
curl -sSL --retry 3 -o sdk.tar.zst https://downloads.openwrt.org/releases/24.10.8/targets/x86/64/openwrt-sdk-24.10.8-x86-64_gcc-13.3.0_musl.Linux-x86_64.tar.zst >>$LOG 2>&1 || fail "download sdk"
[ "$(stat -c%s sdk.tar.zst)" -gt 200000000 ] || fail "sdk size wrong"

step extract-sdk
rm -rf sdk && mkdir -p sdk
tar -I zstd -xf sdk.tar.zst -C sdk --strip-components=1 >>$LOG 2>&1 || fail "extract sdk"

step clone-sources
rm -rf ow ow25
# 24.10.8：ubus / libubox / lua / nettle 用本分支，保证 ABI 与你机器一致
git clone -q --depth 1 --filter=blob:none --no-checkout -b v24.10.8 https://github.com/openwrt/openwrt ow >>$LOG 2>&1 || fail "clone 24.10"
( cd ow && git checkout HEAD -- package/utils/lua package/libs/libubox package/system/ubus package/libs/nettle >>../$LOG 2>&1 ) || fail "checkout 24.10 paths"
# 25.12.7：dnsmasq 包（2.93 + 安全回移补丁）
git clone -q --depth 1 --filter=blob:none --no-checkout -b v25.12.7 https://github.com/openwrt/openwrt ow25 >>$LOG 2>&1 || fail "clone 25.12"
( cd ow25 && git checkout HEAD -- package/network/services/dnsmasq >>../$LOG 2>&1 ) || fail "checkout dnsmasq"
for d in ow/package/system/ubus ow/package/libs/libubox ow/package/utils/lua ow/package/libs/nettle ow25/package/network/services/dnsmasq; do [ -d $d ] || fail "missing $d"; done

step inject
mkdir -p sdk/package/utils sdk/package/libs sdk/package/system sdk/package/network/services
cp -r ow/package/utils/lua sdk/package/utils/ || fail "copy lua"
for d in libubox nettle; do cp -r ow/package/libs/$d sdk/package/libs/ || fail "copy $d"; done
cp -r ow/package/system/ubus sdk/package/system/ || fail "copy ubus"
cp -r ow25/package/network/services/dnsmasq sdk/package/network/services/ || fail "copy dnsmasq"

# dnsmasq 源码改用 OpenWrt 镜像，避免 thekelleys 限流；版本号抬到 r10，便于覆盖设备上旧的 r2
D=sdk/package/network/services/dnsmasq/Makefile
sed -i 's|^PKG_SOURCE_URL:=.*|PKG_SOURCE_URL:=https://sources.cdn.openwrt.org/|' $D
sed -i 's/^PKG_RELEASE:=.*/PKG_RELEASE:=10/' $D
grep -n 'PKG_UPSTREAM_VERSION\|PKG_RELEASE\|PKG_SOURCE_URL\|PKG_HASH' $D | tee -a $LOG
ls sdk/package/network/services/dnsmasq/patches | wc -l | tee -a $LOG

step config
cd sdk || fail "cd sdk"
make defconfig -j4 >>../$LOG 2>&1 || fail "defconfig"
setk() {
  k="$1"; v="$2"
  if [ "$v" = "y" ]; then
    sed -i "s|^# CONFIG_${k} is not set|CONFIG_${k}=y|" .config
    grep -qxF "CONFIG_${k}=y" .config || echo "CONFIG_${k}=y" >> .config
  else
    sed -i "s|^CONFIG_${k}=.*|# CONFIG_${k} is not set|" .config
  fi
}
setk PACKAGE_liblua y
setk PACKAGE_libnettle y
setk LIBNETTLE_MINI y
setk PACKAGE_dnsmasq-full y
setk PACKAGE_dnsmasq n
setk PACKAGE_dnsmasq-dhcpv6 n
# 与官方 full 默认一致：dnssec/dhcpv6/auth/tftp/noid 开，ipset/nftset/conntrack 关（避免额外依赖）
for o in dhcpv6 dnssec auth tftp noid; do setk PACKAGE_dnsmasq_full_$o y; done
for o in ipset nftset conntrack broken_rtc; do setk PACKAGE_dnsmasq_full_$o n; done
make defconfig -j4 >>../$LOG 2>&1 || fail "defconfig 2"
grep -n 'CONFIG_PACKAGE_dnsmasq\|CONFIG_LIBNETTLE' .config | tee -a ../$LOG

step build
for p in package/utils/lua/compile package/libs/libubox/compile package/system/ubus/compile package/libs/nettle/compile package/network/services/dnsmasq/compile; do
  step "$p"
  make $p V=s -j4 >>../$LOG 2>&1 || fail "$p"
done
cd .. || exit 1

step collect
mkdir -p out
cp sdk/bin/packages/x86_64/base/dnsmasq-full_*.ipk out/ 2>>$LOG || true
ls -l out | tee -a $LOG
ls out/*.ipk >/dev/null 2>&1 || fail "no ipk produced"
( cd out && sha256sum *.ipk | tee -a ../$LOG )

{
  echo "dnsmasq-full 构建成功"
  echo
  echo '```'
  ls -l out
  sha256sum out/*.ipk
  echo '```'
} > $RPT

echo "ALL DONE" | tee -a $LOG
