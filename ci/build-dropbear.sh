#!/bin/bash
# 在 GitHub Actions 里编 dropbear 2026.95（修 CVE-2026-146431 ECDSA 侧信道等）
# 目标：iStoreOS 24.10.8 / x86_64 / opkg
set -o pipefail
LOG=build-dropbear.log
RPT=report-dropbear.md
: > $LOG
echo "构建中…" > $RPT
step() { echo "### $*" | tee -a $LOG; }
fail() { echo "FAILED: $1" | tee -a $LOG; { echo "**dropbear 构建失败：$1**"; echo; echo '```'; tail -80 $LOG; echo '```'; } > $RPT; exit 1; }

step apt
sudo apt-get update -qq >>$LOG 2>&1 || fail "apt update"
sudo apt-get install -y -qq zstd build-essential rsync binutils bzip2 autoconf automake libtool pkg-config >>$LOG 2>&1 || fail "apt install"

step download-sdk
curl -sSL --retry 3 -o sdk.tar.zst https://downloads.openwrt.org/releases/24.10.8/targets/x86/64/openwrt-sdk-24.10.8-x86-64_gcc-13.3.0_musl.Linux-x86_64.tar.zst >>$LOG 2>&1 || fail "download sdk"
[ "$(stat -c%s sdk.tar.zst)" -gt 200000000 ] || fail "sdk size wrong"

step extract-sdk
rm -rf sdk && mkdir -p sdk
tar -I zstd -xf sdk.tar.zst -C sdk --strip-components=1 >>$LOG 2>&1 || fail "extract sdk"

step clone-source
rm -rf ow25
git clone -q --depth 1 --filter=blob:none --no-checkout -b v25.12.7 https://github.com/openwrt/openwrt ow25 >>$LOG 2>&1 || fail "clone 25.12"
( cd ow25 && git checkout HEAD -- package/network/services/dropbear >>../$LOG 2>&1 ) || fail "checkout dropbear"
[ -d ow25/package/network/services/dropbear ] || fail "no dropbear dir"

step inject
mkdir -p sdk/package/network/services
cp -r ow25/package/network/services/dropbear sdk/package/network/services/ || fail "copy dropbear"
grep -n 'PKG_VERSION\|PKG_RELEASE' sdk/package/network/services/dropbear/Makefile | head -4 | tee -a $LOG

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
setk PACKAGE_dropbear y
setk DROPBEAR_ECDSA y
setk DROPBEAR_ED25519 y
setk DROPBEAR_CURVE25519 y
setk DROPBEAR_CHACHA20POLY1305 y
setk DROPBEAR_SFTPSERVER y
setk DROPBEAR_SCP y
make defconfig -j4 >>../$LOG 2>&1 || fail "defconfig 2"
grep -n 'CONFIG_PACKAGE_dropbear\|CONFIG_DROPBEAR_ECDSA\|CONFIG_DROPBEAR_ED25519' .config | tee -a ../$LOG

step build
make package/network/services/dropbear/compile V=s -j4 >>../$LOG 2>&1 || fail "dropbear compile"
cd .. || exit 1

step collect
mkdir -p out
# 24.10 SDK 把 ipk 产出到 bin/targets/<arch>/packages，不是 bin/packages/<arch>/base
for d in sdk/bin/targets/x86/64/packages sdk/bin/packages/x86_64/base; do
  if [ -d "$d" ]; then cp -f "$d"/dropbear_*.ipk out/ 2>>$LOG || true; fi
done
ls -l out | tee -a $LOG
ls out/dropbear_*.ipk >/dev/null 2>&1 || fail "no ipk produced"
( cd out && sha256sum dropbear*.ipk | tee -a ../$LOG )

step verify
rm -rf chkd && mkdir chkd && cd chkd || fail "chkd"
tar xzf ../out/dropbear_*.ipk 2>/dev/null || true
[ -f data.tar.gz ] || { ar x ../out/dropbear_*.ipk && tar xzf data.tar.gz; } || fail "unpack"
tar xzf control.tar.gz && grep -E '^(Package|Version|Depends|Architecture)' control | tee -a ../../$LOG
[ -f usr/sbin/dropbear ] || fail "no dropbear binary"
echo "--- NEEDED" | tee -a ../../$LOG
readelf -d usr/sbin/dropbear | grep NEEDED | tee -a ../../$LOG
strings usr/sbin/dropbear | grep -iE 'Dropbear SSH|^20[0-9]{2}\.[0-9]+$' | head -5 | tee -a ../../$LOG
cd .. || exit 1

{
  echo "dropbear 构建成功"
  echo
  echo '```'
  ls -l out
  sha256sum out/*.ipk
  readelf -d chkd/usr/sbin/dropbear | grep NEEDED
  echo '```'
} > $RPT

echo "ALL DONE" | tee -a $LOG
