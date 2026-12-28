#!/bin/bash
# 在 GitHub Actions 里编 dnsmasq-full（2.93 + 25.12.7 的全部安全/兼容补丁）
# 目标：iStoreOS 24.10.8 / x86_64 / opkg
# 关键：本机 libnettle8 是「非 mini-gmp」版（DT_NEEDED libgmp10），所以 nettle 也必须按非 mini 编，
#       否则 dnsmasq 会把 mpz_* 当成 libnettle 自己提供的，上机报 "Error relocating ... mpz_init"。
set -o pipefail
LOG=build.log
RPT=report.md
: > $LOG
echo "构建中…" > $RPT
step() { echo "### $*" | tee -a $LOG; }
fail() { echo "FAILED: $1" | tee -a $LOG; { echo "**构建失败：$1**"; echo; echo '```'; tail -80 $LOG; echo '```'; } > $RPT; exit 1; }

step apt
sudo apt-get update -qq >>$LOG 2>&1 || fail "apt update"
sudo apt-get install -y -qq zstd build-essential rsync binutils >>$LOG 2>&1 || fail "apt install"

step download-sdk
curl -sSL --retry 3 -o sdk.tar.zst https://downloads.openwrt.org/releases/24.10.8/targets/x86/64/openwrt-sdk-24.10.8-x86-64_gcc-13.3.0_musl.Linux-x86_64.tar.zst >>$LOG 2>&1 || fail "download sdk"
[ "$(stat -c%s sdk.tar.zst)" -gt 200000000 ] || fail "sdk size wrong"

step extract-sdk
rm -rf sdk && mkdir -p sdk
tar -I zstd -xf sdk.tar.zst -C sdk --strip-components=1 >>$LOG 2>&1 || fail "extract sdk"

step clone-sources
rm -rf ow ow25
git clone -q --depth 1 --filter=blob:none --no-checkout -b v24.10.8 https://github.com/openwrt/openwrt ow >>$LOG 2>&1 || fail "clone 24.10"
( cd ow && git checkout HEAD -- package/utils/lua package/libs/libjson-c package/libs/libubox package/system/ubus package/libs/gmp package/libs/nettle >>../$LOG 2>&1 ) || fail "checkout 24.10 paths"
git clone -q --depth 1 --filter=blob:none --no-checkout -b v25.12.7 https://github.com/openwrt/openwrt ow25 >>$LOG 2>&1 || fail "clone 25.12"
( cd ow25 && git checkout HEAD -- package/network/services/dnsmasq >>../$LOG 2>&1 ) || fail "checkout dnsmasq"
for d in ow/package/system/ubus ow/package/libs/libubox ow/package/libs/libjson-c ow/package/utils/lua ow/package/libs/nettle ow/package/libs/gmp ow25/package/network/services/dnsmasq; do [ -d $d ] || fail "missing $d"; done

step inject
mkdir -p sdk/package/utils sdk/package/libs sdk/package/system sdk/package/network/services
cp -r ow/package/utils/lua sdk/package/utils/ || fail "copy lua"
for d in libubox libjson-c nettle gmp; do cp -r ow/package/libs/$d sdk/package/libs/ || fail "copy $d"; done
cp -r ow/package/system/ubus sdk/package/system/ || fail "copy ubus"
cp -r ow25/package/network/services/dnsmasq sdk/package/network/services/ || fail "copy dnsmasq"

D=sdk/package/network/services/dnsmasq/Makefile
sed -i 's|^PKG_SOURCE_URL:=.*|PKG_SOURCE_URL:=https://sources.cdn.openwrt.org/|' $D
sed -i 's/^PKG_RELEASE:=.*/PKG_RELEASE:=11/' $D
grep -n 'PKG_UPSTREAM_VERSION\|PKG_RELEASE\|PKG_SOURCE_URL' $D | tee -a $LOG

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
setk PACKAGE_libjson-c y
setk PACKAGE_libnettle y
setk PACKAGE_libgmp y
# 关键：必须关掉 mini-gmp，与路由器上的 libnettle8（依赖 libgmp10）保持一致
setk LIBNETTLE_MINI n
setk PACKAGE_libubox-json y
setk PACKAGE_libubox-lua y
setk PACKAGE_dnsmasq-full y
setk PACKAGE_dnsmasq n
setk PACKAGE_dnsmasq-dhcpv6 n
for o in dhcpv6 dnssec auth tftp noid; do setk PACKAGE_dnsmasq_full_$o y; done
for o in ipset nftset conntrack broken_rtc; do setk PACKAGE_dnsmasq_full_$o n; done
make defconfig -j4 >>../$LOG 2>&1 || fail "defconfig 2"
grep -n 'CONFIG_PACKAGE_dnsmasq\|CONFIG_PACKAGE_libgmp\|CONFIG_LIBNETTLE_MINI\|CONFIG_PACKAGE_libjson-c' .config | tee -a ../$LOG

step build
for p in package/utils/lua/compile package/libs/libjson-c/compile package/libs/gmp/compile package/libs/libubox/compile package/system/ubus/compile package/libs/nettle/compile package/network/services/dnsmasq/compile; do
  step "$p"
  make $p V=s -j4 >>../$LOG 2>&1 || fail "$p"
done

step abi-check
# 1) nettle 必须是 gmp 版（DT_NEEDED libgmp.so.10），才能和机器上的 libnettle8 匹配
NE=$(ls staging_dir/target-x86_64_musl/usr/lib/libnettle.so.8* 2>/dev/null | head -1)
[ -n "$NE" ] || fail "no libnettle in staging"
readelf -d "$NE" | grep -E 'NEEDED|SONAME' | tee -a ../$LOG
grep -q 'libgmp' <(readelf -d "$NE") || fail "staging libnettle 不是 gmp 版（还是 mini-gmp）"
cd .. || exit 1

step collect
mkdir -p out
cp sdk/bin/packages/x86_64/base/dnsmasq-full_*.ipk out/ 2>>$LOG || true
ls -l out | tee -a $LOG
ls out/dnsmasq-full_*.ipk >/dev/null 2>&1 || fail "no ipk produced"
rm -rf chk && mkdir chk && cd chk
( tar xzf ../out/dnsmasq-full_*.ipk 2>/dev/null || true )
[ -f data.tar.gz ] || { ar x ../out/dnsmasq-full_*.ipk && tar xzf data.tar.gz; } || true
echo "--- dnsmasq NEEDED" | tee -a ../../$LOG
readelf -d usr/sbin/dnsmasq 2>/dev/null | grep NEEDED | tee -a ../../$LOG || fail "readelf dnsmasq failed"
echo "--- dnsmasq 未定义的 mpz 符号（应由 libgmp 提供）" | tee -a ../../$LOG
nm -D --undefined-only usr/sbin/dnsmasq 2>/dev/null | grep -c ' mpz_' | tee -a ../../$LOG || true
cd .. || exit 1
( cd out && sha256sum *.ipk | tee -a ../$LOG )

{
  echo "dnsmasq-full 构建成功（r11，非 mini-gmp）"
  echo
  echo '```'
  ls -l out
  sha256sum out/*.ipk
  readelf -d chk/usr/sbin/dnsmasq | grep NEEDED
  echo '```'
} > $RPT

echo "ALL DONE" | tee -a $LOG
