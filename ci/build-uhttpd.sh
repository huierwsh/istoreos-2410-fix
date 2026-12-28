#!/bin/bash
# 在 GitHub Actions 里：下载 SDK → 注入 24.10.8 的 lua/libs/ubus → 把 uhttpd 改到修复提交 → 编译
set -o pipefail
LOG=build-uhttpd.log
RPT=report-uhttpd.md
: > $LOG
echo "构建中…" > $RPT

step() { echo "### $*" | tee -a $LOG; }
fail() { echo "FAILED: $1" | tee -a $LOG; { echo "**uhttpd 构建失败：$1**"; echo; echo '```'; tail -60 $LOG; echo '```'; } > $RPT; exit 1; }

step apt
sudo apt-get update -qq >>$LOG 2>&1 || fail "apt update"
sudo apt-get install -y -qq zstd build-essential rsync >>$LOG 2>&1 || fail "apt install"

step download-sdk
curl -sSL --retry 3 -o sdk.tar.zst https://downloads.openwrt.org/releases/24.10.8/targets/x86/64/openwrt-sdk-24.10.8-x86-64_gcc-13.3.0_musl.Linux-x86_64.tar.zst >>$LOG 2>&1 || fail "download sdk"
[ "$(stat -c%s sdk.tar.zst)" -gt 200000000 ] || fail "sdk size wrong"

step extract-sdk
rm -rf sdk && mkdir -p sdk
tar -I zstd -xf sdk.tar.zst -C sdk --strip-components=1 >>$LOG 2>&1 || fail "extract sdk"

step clone-base
rm -rf ow
P="package/utils/lua package/libs/libubox package/libs/libjson-c package/libs/mbedtls package/libs/ustream-ssl package/system/ubus package/network/services/uhttpd"
git clone -q --depth 1 --filter=blob:none --no-checkout -b v24.10.8 https://github.com/openwrt/openwrt ow >>$LOG 2>&1 || fail "clone openwrt"
( cd ow && git checkout HEAD -- $P >>../$LOG 2>&1 ) || {
  echo "checkout 指定路径失败，回退到完整浅克隆" | tee -a $LOG
  rm -rf ow
  git clone -q --depth 1 -b v24.10.8 https://github.com/openwrt/openwrt ow >>$LOG 2>&1 || fail "fallback clone"
}
for d in package/utils/lua package/network/services/uhttpd package/system/ubus; do [ -d ow/$d ] || fail "missing $d"; done

step inject-and-patch
mkdir -p sdk/package/utils sdk/package/libs sdk/package/network/services sdk/package/system || fail "mkdir sdk package"
cp -r ow/package/utils/lua sdk/package/utils/ || fail "copy lua"
for d in libubox libjson-c mbedtls ustream-ssl; do cp -r ow/package/libs/$d sdk/package/libs/ || fail "copy $d"; done
cp -r ow/package/system/ubus sdk/package/system/ || fail "copy ubus"
cp -r ow/package/network/services/uhttpd sdk/package/network/services/ || fail "copy uhttpd"

# uhttpd 源码已直接升到修复提交，24.10.8 包里的旧补丁与其冲突 → 删除
rm -rf sdk/package/network/services/uhttpd/patches

# SDK 里没 ucode：关掉 uhttpd 的 ucode 插件（Prepare 钩子需在第一个 BuildPackage 前面定义）
python3 - <<'EOF' || fail "patch uhttpd nolua/ucode"
import re
p='sdk/package/network/services/uhttpd/Makefile'
s=open(p).read()
hook='''define Build/Prepare\n\t$(call Build/Prepare/Default)\n\tsed -i \"/^OPTION(UCODE_SUPPORT/s/ON)/OFF)/\" $(PKG_BUILD_DIR)/CMakeLists.txt\nendef\n\n'''
m=re.search(r'\$\(eval \$\(call BuildPackage,', s)
assert m, 'no BuildPackage line'
s=s[:m.start()]+hook+s[m.start():]
open(p,'w').write(s)
EOF
grep -n 'Build/Prepare\|OPTION(UCODE' sdk/package/network/services/uhttpd/Makefile | tee -a $LOG

M=sdk/package/network/services/uhttpd/Makefile
sed -i 's/^PKG_RELEASE:=.*/PKG_RELEASE:=7/' $M
sed -i 's/^PKG_SOURCE_DATE:=.*/PKG_SOURCE_DATE:=2026-11-05/' $M
sed -i 's/^PKG_SOURCE_VERSION:=.*/PKG_SOURCE_VERSION:=93b05e0b65d91c23c5aa8fdde378df1f174ec71d/' $M
sed -i '/^PKG_MIRROR_HASH:=/d' $M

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
setk PACKAGE_libubox-json y
setk PACKAGE_libustream-mbedtls y
setk PACKAGE_libustream-openssl n
setk PACKAGE_libustream-wolfssl n
setk PACKAGE_libubox-lua n
setk PACKAGE_libubus-lua n
setk PACKAGE_uhttpd-mod-lua n
setk PACKAGE_uhttpd-mod-ucode n
make defconfig -j4 >>../$LOG 2>&1 || fail "defconfig 2"

step build
for p in package/utils/lua/compile package/libs/libjson-c/compile package/libs/libubox/compile package/system/ubus/compile package/libs/mbedtls/compile package/libs/ustream-ssl/compile package/network/services/uhttpd/compile; do
  step "$p"
  make $p V=s -j4 >>../$LOG 2>&1 || fail "$p"
done
cd .. || exit 1

step collect
mkdir -p out
cp sdk/bin/packages/x86_64/base/uhttpd*.ipk out/ 2>>$LOG || true
ls -l out | tee -a $LOG
ls out/uhttpd*.ipk >/dev/null 2>&1 || fail "no ipk produced"
( cd out && sha256sum uhttpd*.ipk | tee -a ../$LOG )

{
  echo "uhttpd 构建成功"
  echo
  echo '```'
  ls -l out
  sha256sum out/uhttpd*.ipk
  echo '```'
} > $RPT

echo "ALL DONE" | tee -a $LOG
