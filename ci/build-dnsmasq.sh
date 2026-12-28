#!/bin/bash
# 在 GitHub Actions 里编 dnsmasq-full（2.93 + 25.12.7 的全部安全/兼容补丁）
# 目标：iStoreOS 24.10.8 / x86_64 / opkg
# ABI 对齐要点：路由器上的 libnettle8 是「非 mini-gmp」版（libnettle8 依赖 libgmp10），
#               所以这里必须 LIBNETTLE_MINI=n，让 dnsmasq 链接 -lnettle -lhogweed -lgmp，
#               符号是 __gmpz_*；若走 mini-gmp 就会变成裸 mpz_*，上机报 "Error relocating ... mpz_init"。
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
cd .. || exit 1

step collect
mkdir -p out
cp sdk/bin/packages/x86_64/base/dnsmasq-full_*.ipk out/ 2>>$LOG || true
ls -l out | tee -a $LOG
ls out/dnsmasq-full_*.ipk >/dev/null 2>&1 || fail "no ipk produced"
( cd out && sha256sum *.ipk | tee -a ../$LOG )

step abi-verify
# 真正要验证的是 dnsmasq 自己的动态依赖和符号命名，而不是 staging 里的 libnettle
rm -rf chk && mkdir chk && cd chk || fail "chk dir"
tar xzf ../out/dnsmasq-full_*.ipk 2>/dev/null || true
[ -f data.tar.gz ] || { ar x ../out/dnsmasq-full_*.ipk && tar xzf data.tar.gz; } || fail "unpack ipk"
[ -x usr/sbin/dnsmasq ] || chmod +x usr/sbin/dnsmasq 2>/dev/null || true
[ -f usr/sbin/dnsmasq ] || fail "no dnsmasq binary in ipk"
echo "--- NEEDED" | tee -a ../../$LOG
readelf -d usr/sbin/dnsmasq | grep NEEDED | tee -a ../../$LOG
for l in libnettle.so.8 libhogweed libgmp.so; do
  readelf -d usr/sbin/dnsmasq | grep -q "$l" || fail "dnsmasq 缺少动态依赖 $l"
done
echo "--- 未定义符号（gmp 应是 __gmpz_* 前缀）" | tee -a ../../$LOG
nm -D --undefined-only usr/sbin/dnsmasq 2>/dev/null | grep -E 'gmpz_init|gmpz_import| mpz_(init|import)$' | tee -a ../../$LOG
nm -D --undefined-only usr/sbin/dnsmasq 2>/dev/null | grep -q '__gmpz_init' || fail "没找到 __gmpz_init，可能又走成 mini-gmp 了"
nm -D --undefined-only usr/sbin/dnsmasq 2>/dev/null | grep -qE ' mpz_init$' && fail "出现裸 mpz_init（mini-gmp 符号），上机会 relocation 失败"
cd .. || exit 1

{
  echo "dnsmasq-full 构建成功（2.93-r11，gmp 版 ABI）"
  echo
  echo '```'
  ls -l out
  sha256sum out/*.ipk
  readelf -d chk/usr/sbin/dnsmasq | grep NEEDED
  echo '```'
} > $RPT

echo "ALL DONE" | tee -a $LOG
