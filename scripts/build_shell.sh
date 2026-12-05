#!/bin/bash
# 目标：用官方 Cocos2d-JS v3.6 源码，在 macOS runner 上编出一个「空壳」iOS app
# 产物：out/shell36.ipa（未签名，只含模板 demo 资源，随后本地再注入造梦西游4 assets）
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK=/tmp/w
SRC=/tmp/w/src
ZIP=$WORK/cocos2d-js-v3.6.zip
PROJ=/tmp/proj
OUT="$ROOT/out"
LOG=/tmp/build.log

mkdir -p "$WORK" "$OUT"

echo "===== [1/6] 取引擎包 ====="
if [ ! -s "$ZIP" ]; then
  for U in \
    "http://cdn.cocos2d-x.org/cocos2d-js-v3.6.zip" \
    "https://cdn.cocos2d-x.org/cocos2d-js-v3.6.zip" ; do
    echo "try $U"
    if curl -L --retry 3 --retry-delay 5 --max-time 1500 -o "$ZIP" "$U"; then
      SZ=$(stat -f%z "$ZIP" 2>/dev/null || stat -c%s "$ZIP")
      echo "downloaded $SZ bytes"
      [ "$SZ" -gt 300000000 ] && break
    fi
  done
fi
[ -s "$ZIP" ] || { echo "FAIL: 引擎包下载失败"; exit 1; }

echo "===== [2/6] 解包 ====="
rm -rf "$SRC"
unzip -q -o "$ZIP" -d "$SRC"
ROOTDIR=$(find "$SRC" -maxdepth 1 -mindepth 1 -type d | head -1)
echo "ROOTDIR=$ROOTDIR"
echo "--- 顶层 ---"; ls "$ROOTDIR"
echo "--- frameworks ---"; ls "$ROOTDIR/frameworks" || true
echo "--- templates ---"; ls "$ROOTDIR/templates" || true

echo "===== [3/6] 组装工程（等价于 cocos new -l js 的复制逻辑） ====="
rm -rf "$PROJ"
cp -R "$ROOTDIR/templates/js-template-default" "$PROJ"
mkdir -p "$PROJ/frameworks"
# js-bindings：JSB 层 + SpiderMonkey 预编译库
cp -R "$ROOTDIR/frameworks/js-bindings" "$PROJ/frameworks/js-bindings"
# 引擎核心：放进 js-bindings/cocos2d-x（模板工程就是这么引用 ../../js-bindings/cocos2d-x）
if [ -d "$ROOTDIR/frameworks/cocos2d-x" ]; then
  rm -rf "$PROJ/frameworks/js-bindings/cocos2d-x"
  cp -R "$ROOTDIR/frameworks/cocos2d-x" "$PROJ/frameworks/js-bindings/cocos2d-x"
elif [ -d "$ROOTDIR/cocos2d-x" ]; then
  rm -rf "$PROJ/frameworks/js-bindings/cocos2d-x"
  cp -R "$ROOTDIR/cocos2d-x" "$PROJ/frameworks/js-bindings/cocos2d-x"
else
  echo "FAIL: 找不到 cocos2d-x 引擎目录"; find "$ROOTDIR" -maxdepth 3 -name "cocos2d_libs.xcodeproj" ; exit 1
fi

PBX="$PROJ/frameworks/runtime-src/proj.ios_mac/HelloJavascript.xcodeproj/project.pbxproj"
[ -f "$PBX" ] || { echo "FAIL: 找不到模板工程 pbxproj"; find "$PROJ/frameworks/runtime-src" -maxdepth 3 -name "*.xcodeproj"; exit 1; }

echo "===== [4/6] 打补丁（老工程适配新 Xcode） ====="
python3 - "$PBX" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p, encoding='utf-8', errors='replace').read()
orig = s

# 部署目标抬到 11.0（老工程写 5.0/8.0，新 SDK 不再支持）
s = re.sub(r'IPHONEOS_DEPLOYMENT_TARGET = [0-9.]+;', 'IPHONEOS_DEPLOYMENT_TARGET = 11.0;', s)
# 位码已废弃
s = re.sub(r'ENABLE_BITCODE = YES;', 'ENABLE_BITCODE = NO;', s)
# 架构：只留 arm64
s = re.sub(r'VALID_ARCHS = [^;]+;', 'VALID_ARCHS = arm64;', s)
s = re.sub(r'ARCHS = [^;]+;', 'ARCHS = arm64;', s)
# 关掉签名要求（自签由用户后续处理）
s = re.sub(r'CODE_SIGN_IDENTITY = [^;]+;', 'CODE_SIGN_IDENTITY = "";', s)
s = s.replace('CODE_SIGN_STYLE = Automatic;', 'CODE_SIGN_STYLE = Manual;')

open(p, 'w', encoding='utf-8').write(s)
print('pbxproj patched: changed' if s != orig else 'pbxproj patched: no-op')
PY

# 引擎侧疑似 UIWebView 用法：新 SDK 已移除头文件，先做安全替换（若不存在则跳过）
grep -rl "UIWebView" "$PROJ/frameworks/js-bindings" 2>/dev/null | while read -r f; do
  echo "UIWebView hit: $f"
done || true

echo "===== [5/6] xcodebuild ====="
cd "$PROJ/frameworks/runtime-src/proj.ios_mac"
xcodebuild -list -project HelloJavascript.xcodeproj || true
SCHEME=$(xcodebuild -list -project HelloJavascript.xcodeproj 2>/dev/null | awk '/Schemes:/{f=1;next} f&&NF{if($0 ~ /iOS/){print $0; exit}}' | xargs)
echo "SCHEME=[$SCHEME]"
[ -n "$SCHEME" ] || SCHEME="HelloJavascript iOS"

set +e
xcodebuild -project HelloJavascript.xcodeproj -scheme "$SCHEME" \
  -configuration Release -sdk iphoneos -derivedDataPath /tmp/dd \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO EXPANDED_CODE_SIGN_IDENTITY="" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  build 2>&1 | tee "$LOG"
RC=${PIPESTATUS[0]}
set -e
if [ $RC -ne 0 ]; then
  echo "===== 构建失败，最后 120 行 ====="
  tail -120 "$LOG"
  echo "===== 编译错误汇总 ====="
  grep -E "error:" "$LOG" | sort -u | head -40
  exit $RC
fi

echo "===== [6/6] 打包 ipa ====="
APP=$(find /tmp/dd/Build/Products/Release-iphoneos -maxdepth 1 -name "*.app" | head -1)
echo "APP=$APP"
[ -n "$APP" ] || { echo "FAIL: 没有产物 .app"; ls -R /tmp/dd/Build/Products | head -50; exit 1; }
PKG=/tmp/pkg; rm -rf "$PKG"; mkdir -p "$PKG/Payload"
ditto "$APP" "$PKG/Payload/$(basename "$APP")"
( cd "$PKG" && zip -qry "$OUT/shell36.ipa" Payload )
ls -la "$OUT"
lipo -info "$PKG/Payload/$(basename "$APP")/$(basename "$APP" .app)" 2>/dev/null || \
  file "$PKG/Payload/$(basename "$APP")/$(basename "$APP" .app)" 2>/dev/null || true
echo "OK: $OUT/shell36.ipa"
