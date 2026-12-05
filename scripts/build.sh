#!/bin/bash
# 组装 cocos2d-js v3.6 的 iOS 工程并编译，产出未签名 ipa
#   js 部分  : cocos2d-js v3.6（templates + js-bindings）
#   引擎本体 : cocos2d-x 3.6（官方发布包里没有，必须单独取）
#   预编译库 : cocos2d-x-3rd-party-libs-bin v3-deps-47（含 spidermonkey/curl 等 iOS .a）
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
W=/tmp/w
PROJ=/tmp/proj
OUT="$ROOT/out"
LOG=/tmp/build.log
mkdir -p "$W" "$OUT"
cd "$W"

say(){ echo; echo "===== $* ====="; }
get(){ # get <url> <out> <minbytes> [alturl]
  local url="$1" out="$2" min="$3" alt="${4:-}"
  if [ -s "$out" ]; then
    local sz; sz=$(wc -c <"$out"); [ "$sz" -ge "$min" ] && { echo "  cached $out ($sz)"; return 0; }
  fi
  for U in "$url" ${alt:+"$alt"}; do
    echo "  fetch $U"
    curl -sL --retry 3 --retry-delay 4 --max-time 1800 -o "$out" "$U" || { echo "  curl rc=$? (progress bar suppressed)"; }
    local sz; sz=$(wc -c <"$out" 2>/dev/null || echo 0)
    echo "  got $sz bytes"
    [ "$sz" -ge "$min" ] && return 0
    rm -f "$out"
  done
  return 1
}

# ---------------- 1. 取源 ----------------
say "[1/6] 取 cocos2d-js（含 templates + js-bindings）"
get "https://cdn.cocos2d-x.org/cocos2d-js-v3.6.zip" "$W/js.zip" 300000000 \
    "https://github.com/cocos2d/cocos2d-js/archive/refs/tags/Cocos2d-JS-v3.6.zip" || { echo "FAIL: js 源"; exit 1; }

say "[1b/6] 取 cocos2d-x 3.6 引擎本体"
get "https://github.com/cocos2d/cocos2d-x/archive/refs/tags/cocos2d-x-3.6.zip" "$W/x.zip" 40000000 \
    "https://gitee.com/mirrors/cocos2d-x/repository/archive/cocos2d-x-3.6.zip" || { echo "FAIL: x 源"; exit 1; }

say "[1c/6] 取第三方预编译库 v3-deps-47"
get "https://github.com/cocos2d/cocos2d-x-3rd-party-libs-bin/archive/v3-deps-47.zip" "$W/d47.zip" 40000000 || { echo "FAIL: deps 源"; exit 1; }

say "[1d/6] 取 plugin-x（js-bindings 的 pluginx 绑定源码，cocos2d-x 里是空子模块）"
PXOK=0
for U in \
  "https://github.com/cocos2d-x/plugin-x/archive/refs/tags/v3.6.zip" \
  "https://github.com/cocos2d-x/plugin-x/archive/refs/heads/master.zip" \
  "https://github.com/cocos2d/plugin-x/archive/refs/heads/master.zip" ; do
  echo "  try $U"
  curl -sL --max-time 300 -o "$W/px.zip" "$U" || { echo "  curl rc=$?"; continue; }
  SZ=$(wc -c <"$W/px.zip"); echo "  got $SZ"
  if [ "$SZ" -gt 30000 ]; then
    unzip -t "$W/px.zip" >"$W/pxtest.log" 2>&1
    if [ $? -eq 0 ]; then
      rm -rf "$W/ex/px"; mkdir -p "$W/ex/px"
      unzip -q -o "$W/px.zip" -d "$W/ex/px" && PXOK=1 && break
    else
      echo "  zip 校验失败："; tail -5 "$W/pxtest.log"
    fi
  fi
done
if [ "$PXOK" = "1" ]; then
  PXR=$(find "$W/ex/px" -maxdepth 1 -mindepth 1 -type d | head -1)
  echo "PXR=$PXR"; ls "$PXR" | head -20
  echo "--- pluginx 关键文件 ---"; ls "$PXR/jsbindings/auto" 2>/dev/null | head -5
else
  echo "  WARN: plugin-x 取不到"
fi

# ---------------- 2. 解包 ----------------
say "[2/6] 解包"
rm -rf "$W/ex"; mkdir -p "$W/ex"
unzip -q -o "$W/js.zip" -d "$W/ex/js"
JSR=$(find "$W/ex/js" -maxdepth 2 -name "templates" -type d | head -1 | xargs dirname)
echo "JSR=$JSR"
echo "--- JSR 顶层 ---"; ls "$JSR"
echo "--- frameworks 内容（关键：有没有 cocos2d-x）---"; ls -la "$JSR/frameworks"
echo "--- js-bindings 内容 ---"; ls -la "$JSR/frameworks/js-bindings"
echo "--- 完整包内 js-bindings/cocos2d-x（是否为完整发布版）---"
ls "$JSR/frameworks/js-bindings/cocos2d-x" 2>/dev/null | head -25
echo "--- 其中 plugin ---"; ls "$JSR/frameworks/js-bindings/cocos2d-x/plugin" 2>/dev/null | head -10
echo "--- 其中 external ---"; ls "$JSR/frameworks/js-bindings/cocos2d-x/external" 2>/dev/null | head -15
echo "--- 其中是否有 cocos2d_libs.xcodeproj ---"
ls "$JSR/frameworks/js-bindings/cocos2d-x/build/cocos2d_libs.xcodeproj" 2>/dev/null | head -5 || echo "  NO xcodeproj"

unzip -q -o "$W/x.zip" -d "$W/ex/x"
XSR=$(find "$W/ex/x" -maxdepth 1 -mindepth 1 -type d | head -1)
echo "XSR=$XSR"
echo "--- XSR 顶层 ---"; ls "$XSR"
echo "--- XSR build 工程 ---"; ls "$XSR/build" 2>/dev/null | head
echo "--- XSR cocos2dx/platform/third_party ---"; ls "$XSR/cocos2dx/platform/third_party" 2>/dev/null | head

unzip -q -o "$W/d47.zip" -d "$W/ex/deps"
DSR=$(find "$W/ex/deps" -maxdepth 1 -mindepth 1 -type d | head -1)
echo "DSR=$DSR"
echo "--- DEPS 顶层 ---"; ls "$DSR"
echo "--- DEPS 里 .a 总数 ---"; find "$DSR" -name "*.a" | wc -l
echo "--- DEPS 里 ios 的 .a（前 20）---"; find "$DSR" -name "*.a" | grep -i "/ios/" | head -20
echo "--- DEPS 里 spidermonkey ---"; find "$DSR" -path "*spidermonkey*" -name "*.a" | head
echo "--- DEPS 里 libcurl ---"; find "$DSR" -name "libcurl*" | head

# ---------------- 3. 组装 ----------------
say "[3/6] 组装工程"
rm -rf "$PROJ"
cp -R "$JSR/templates/js-template-default" "$PROJ"
mkdir -p "$PROJ/frameworks"
rm -rf "$PROJ/frameworks/js-bindings"
cp -R "$JSR/frameworks/js-bindings" "$PROJ/frameworks/js-bindings"
# 引擎本体塞进模板期望的位置
rm -rf "$PROJ/frameworks/js-bindings/cocos2d-x"
cp -R "$XSR" "$PROJ/frameworks/js-bindings/cocos2d-x"
XCX="$PROJ/frameworks/js-bindings/cocos2d-x"

say "[3b/6] 合并预编译库到 external"
mkdir -p "$XCX/external"
cp -R "$DSR"/* "$XCX/external/" 2>/dev/null || true
rm -rf "$XCX/external/fbx-conv"
# spidermonkey 在 js-bindings/external 下，而引擎工程按 external/spidermonkey 引用，必须并进去
if [ -d "$PROJ/frameworks/js-bindings/external/spidermonkey" ]; then
  mkdir -p "$XCX/external/spidermonkey"
  cp -R "$PROJ/frameworks/js-bindings/external/spidermonkey/." "$XCX/external/spidermonkey/"
  echo "  merged spidermonkey -> cocos2d-x/external/spidermonkey"
  ls "$XCX/external/spidermonkey" | head
  echo "  ios libjs_static:"; find "$XCX/external/spidermonkey" -name "libjs_static.a" | head -3
fi
echo "--- external 顶层 ---"; ls "$XCX/external" | head -40
echo "--- external 里 ios .a 数量 ---"; find "$XCX/external" -name "*.a" | grep -i "/ios/" | wc -l
echo "--- libjs_static ---"; find "$XCX/external" -name "libjs_static.a" | head

# 老模板硬编码引用 cocos2dx/platform/third_party/ios/libraries/*.a，按名字回填
LIBDIR="$XCX/cocos2dx/platform/third_party/ios/libraries"
mkdir -p "$LIBDIR"
for lib in libcurl libpng libjpeg libtiff libwebp libfreetype libwebsockets libchipmunk libz; do
  src=$(find "$XCX/external" -path "*prebuilt/ios*" -name "$lib.a" | head -1)
  if [ -z "$src" ]; then
    src=$(find "$XCX/external" -name "$lib.a" \
      | grep -vE "/(android|win32|linux|mac|winrt|wp_8|x86)" | head -1)
  fi
  if [ -n "$src" ]; then cp "$src" "$LIBDIR/" && echo "  backfill $lib.a <- $src"
  else echo "  (skip) $lib.a 未在 external 找到"; fi
done
echo "--- LIBDIR 内容 ---"; ls "$LIBDIR" 2>/dev/null | head -20

# plugin-x 合入引擎的 plugin 目录（空子模块位置）
if [ "${PXOK:-0}" = "1" ] && [ -n "${PXR:-}" ]; then
  mkdir -p "$XCX/plugin"
  cp -R "$PXR/." "$XCX/plugin/" 2>/dev/null || true
  echo "--- 合入后 plugin 目录 ---"; ls "$XCX/plugin" | head -15
  echo "--- pluginx 绑定文件 ---"; ls "$XCX/plugin/jsbindings/auto" 2>/dev/null | head -5
fi

say "[3c/6] 关键文件自检"
for f in \
  "$PROJ/frameworks/js-bindings/cocos2d-x/build/cocos2d_libs.xcodeproj/project.pbxproj" \
  "$PROJ/frameworks/js-bindings/bindings/proj.ios_mac/cocos2d_js_bindings.xcodeproj/project.pbxproj" \
  "$PROJ/frameworks/runtime-src/proj.ios_mac/HelloJavascript.xcodeproj/project.pbxproj" \
  "$PROJ/frameworks/js-bindings/cocos2d-x/external/spidermonkey/prebuilt/ios/libjs_static.a" \
  "$PROJ/frameworks/js-bindings/cocos2d-x/cocos2dx/platform/third_party/ios/libraries/libcurl.a" ; do
  [ -e "$f" ] && echo "  OK   $f" || echo "  MISS $f"
done
echo "--- 整个工程里的 .a 总数 ---"
find "$PROJ" -name "*.a" | wc -l
echo "--- 架构检查（fat 头）---"
for a in $(find "$PROJ" -name "*.a" | head -8); do
  python3 - "$a" <<'PY'
import sys,struct
p=sys.argv[1]
try:
    d=open(p,'rb').read(8)
    m=struct.unpack('>I',d[:4])[0]
    if m in (0xcafebabe,0xbebafeca):
        n=struct.unpack('>I',open(p,'rb').read(8)[4:8])[0]
        arches=[]
        b=open(p,'rb').read(8+20*n)
        for i in range(n):
            ct=struct.unpack('>i',b[8+i*20:12+i*20])[0]
            arches.append({7:'i386',12:'armv7',0x0100000c:'arm64',0x01000007:'x86_64'}.get(ct,hex(ct)))
        print('  FAT  %-50s %s' % (p.split('/')[-1], arches))
    else:
        print('  THIN %-50s magic=%s' % (p.split('/')[-1], d[:4].hex()))
except Exception as e:
    print('  ERR',p,e)
PY
done

say "[3d/6] pbxproj 引用完整性 + arm64 切片校验"
python3 "$ROOT/scripts/check_refs.py" \
  "$PROJ/frameworks/runtime-src/proj.ios_mac/HelloJavascript.xcodeproj/project.pbxproj" "$PROJ" || true
python3 "$ROOT/scripts/check_refs.py" \
  "$PROJ/frameworks/js-bindings/bindings/proj.ios_mac/cocos2d_js_bindings.xcodeproj/project.pbxproj" "$PROJ" || true
python3 "$ROOT/scripts/check_refs.py" \
  "$XCX/build/cocos2d_libs.xcodeproj/project.pbxproj" "$XCX" || true
echo "--- LIBDIR 里每个 .a 是否含 arm64 ---"
python3 - "$LIBDIR" <<'PY'
import os,struct,sys
d=sys.argv[1]
for f in sorted(os.listdir(d)):
    if not f.endswith('.a'): continue
    p=os.path.join(d,f)
    b=open(p,'rb').read(8+20*8)
    m=struct.unpack('>I',b[:4])[0]
    arch=[]
    if m in (0xcafebabe,0xbebafeca):
        n=struct.unpack('>I',b[4:8])[0]
        for i in range(n):
            ct=struct.unpack('>i',b[8+i*20:12+i*20])[0]
            arch.append({7:'i386',12:'armv7',0x0100000c:'arm64',0x01000007:'x86_64'}.get(ct,hex(ct)))
    ok='arm64' in arch
    print('  %-18s %-45s %s' % (f, ','.join(arch), 'OK' if ok else 'NO-ARM64'))
PY

# ---------------- 4. 打补丁 ----------------
say "[4/6] 适配新 SDK"
STUB="$ROOT/scripts/stub/UIWebViewImpl-ios.mm"
if [ -f "$STUB" ]; then
  for f in $(find "$XCX/cocos" -name "UIWebViewImpl-ios.mm" 2>/dev/null); do cp -v "$STUB" "$f"; done
  for f in $(find "$XCX/cocos" -name "UIWebView.mm" 2>/dev/null); do cp -v "$STUB" "$f"; done
fi
for PBX in "$PROJ/frameworks/runtime-src/proj.ios_mac/HelloJavascript.xcodeproj/project.pbxproj" \
           "$PROJ/frameworks/js-bindings/bindings/proj.ios_mac/cocos2d_js_bindings.xcodeproj/project.pbxproj" \
           "$XCX/build/cocos2d_libs.xcodeproj/project.pbxproj" ; do
  [ -f "$PBX" ] || { echo "  skip(no file) $PBX"; continue; }
  python3 - "$PBX" <<'PY'
import re,sys
p=sys.argv[1]; s=open(p,encoding='utf-8',errors='replace').read(); o=s
s=re.sub(r'IPHONEOS_DEPLOYMENT_TARGET = [0-9.]+;','IPHONEOS_DEPLOYMENT_TARGET = 11.0;',s)
s=re.sub(r'ENABLE_BITCODE = YES;','ENABLE_BITCODE = NO;',s)
s=re.sub(r'VALID_ARCHS = [^;]+;','VALID_ARCHS = arm64;',s)
s=re.sub(r'ARCHS = [^;]+;','ARCHS = arm64;',s)
s=re.sub(r'CODE_SIGN_IDENTITY = [^;]+;','CODE_SIGN_IDENTITY = "";',s)
s=s.replace('CODE_SIGN_STYLE = Automatic;','CODE_SIGN_STYLE = Manual;')
s=re.sub(r'CLANG_CXX_LANGUAGE_STANDARD = [^;]+;','CLANG_CXX_LANGUAGE_STANDARD = "gnu++11";',s)
s=re.sub(r'GCC_C_LANGUAGE_STANDARD = [^;]+;','GCC_C_LANGUAGE_STANDARD = "gnu99";',s)
s=s.replace('-fembed-bitcode','')
open(p,'w',encoding='utf-8').write(s)
print(('  patched ' if s!=o else '  noop ')+p.split('/')[-3])
PY
done

# ---------------- 5. 构建 ----------------
if [ "${SKIP_BUILD:-0}" = "1" ]; then
  say "[5/6] SKIP_BUILD=1：跳过 xcodebuild"
  echo "--- 工程体积 ---"; du -sh "$PROJ" 2>/dev/null
  echo "--- 目录树（js-bindings 一级）---"; ls "$XCX"
  echo "SKIP_BUILD DONE"
  exit 0
fi
say "[5/6] xcodebuild"
cd "$PROJ/frameworks/runtime-src/proj.ios_mac"
xcodebuild -list -project HelloJavascript.xcodeproj 2>&1 | head -30 || true
SCHEME=$(xcodebuild -list -project HelloJavascript.xcodeproj 2>/dev/null | awk '/Schemes:/{f=1;next} f&&NF{print; exit}' | xargs)
[ -n "${SCHEME:-}" ] || SCHEME="HelloJavascript iOS"
echo "SCHEME=[$SCHEME]"

set +e
xcodebuild -project HelloJavascript.xcodeproj -scheme "$SCHEME" \
  -configuration Release -sdk iphoneos -derivedDataPath /tmp/dd \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO EXPANDED_CODE_SIGN_IDENTITY="" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO ENABLE_BITCODE=NO \
  CLANG_CXX_LANGUAGE_STANDARD="gnu++11" GCC_C_LANGUAGE_STANDARD="gnu99" \
  build 2>&1 | tee "$LOG"
RC=${PIPESTATUS[0]}
set -e 2>/dev/null || true
if [ $RC -ne 0 ]; then
  say "构建失败 rc=$RC"
  echo "--- error 汇总（去重计数）---"
  grep -E "error:" "$LOG" | sed 's/^.*error: //' | sort | uniq -c | sort -rn | head -40
  echo "--- 出错文件 TOP ---"
  grep -E "error:" "$LOG" | sed 's/:.*//' | sed 's|.*/||' | sort | uniq -c | sort -rn | head -25
  echo "--- 最后 60 行 ---"
  tail -60 "$LOG"
  exit $RC
fi

# ---------------- 6. 打包 ----------------
say "[6/6] 打包 ipa"
APP=$(find /tmp/dd/Build/Products/Release-iphoneos -maxdepth 1 -name "*.app" | head -1)
echo "APP=$APP"
[ -n "$APP" ] || { echo "FAIL 无 .app"; ls /tmp/dd/Build/Products 2>/dev/null; exit 1; }
PKG=/tmp/pkg; rm -rf "$PKG"; mkdir -p "$PKG/Payload"
ditto "$APP" "$PKG/Payload/$(basename "$APP")"
( cd "$PKG" && zip -qry "$OUT/shell36.ipa" Payload )
ls -la "$OUT"
BIN="$PKG/Payload/$(basename "$APP")/$(basename "$APP" .app)"
file "$BIN" 2>/dev/null; lipo -info "$BIN" 2>/dev/null
echo "DONE: $OUT/shell36.ipa"
