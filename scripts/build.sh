#!/bin/bash
# 组装 cocos2d-js v3.6 的 iOS 工程并编译，产出未签名 ipa
# 两种取源：①官方完整发布包（cdn，若速度快）②GitHub archive + 第三方预编译库拼装
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
W=/tmp/w
PROJ=/tmp/proj
OUT="$ROOT/out"
LOG=/tmp/build.log
mkdir -p "$W" "$OUT"
cd "$W"

say(){ echo; echo "===== $* ====="; }
get(){ # get <url> <out> <minbytes>
  local url="$1" out="$2" min="$3"
  if [ -s "$out" ]; then
    local sz; sz=$(wc -c <"$out"); [ "$sz" -ge "$min" ] && { echo "  cached $out ($sz)"; return 0; }
  fi
  echo "  fetch $url"
  curl -L --retry 3 --retry-delay 4 --max-time 1800 -o "$out" "$url" || { echo "  curl rc=$?"; return 1; }
  local sz; sz=$(wc -c <"$out")
  echo "  got $sz bytes"
  [ "$sz" -ge "$min" ] || { echo "  TOO SMALL (need $min)"; rm -f "$out"; return 1; }
}

# ---------------- 1. 取源 ----------------
say "[1/7] 取 cocos2d-js v3.6（优先官方 CDN 完整包）"
FULL=$W/full.zip
OK=1
get "https://cdn.cocos2d-x.org/cocos2d-js-v3.6.zip" "$FULL" 300000000 || \
get "http://cdn.cocos2d-x.org/cocos2d-js-v3.6.zip" "$FULL" 300000000 || OK=0
echo "FULL_OK=$OK"
if [ "$OK" = "0" ]; then
  rm -f "$FULL"
  say "[1b/7] 回退：GitHub archive 路线取三份"
  get "https://github.com/cocos2d/cocos2d-js/archive/refs/tags/Cocos2d-JS-v3.6.zip" "$W/js.zip" 150000000 || \
  get "https://gitee.com/mirrors/cocos2d-js/repository/archive/Cocos2d-JS-v3.6.zip" "$W/js.zip" 150000000 || { echo "FAIL js"; exit 1; }
  get "https://github.com/cocos2d/cocos2d-x/archive/refs/tags/cocos2d-x-3.6.zip" "$W/x.zip" 40000000 || \
  get "https://gitee.com/mirrors/cocos2d-x/repository/archive/cocos2d-x-3.6.zip" "$W/x.zip" 40000000 || { echo "FAIL x"; exit 1; }
  get "https://github.com/cocos2d/cocos2d-x-3rd-party-libs-bin/archive/v3-deps-47.zip" "$W/d47.zip" 40000000 || { echo "FAIL deps"; exit 1; }
fi

# ---------------- 2. 解包 ----------------
say "[2/7] 解包"
rm -rf "$W/ex"; mkdir -p "$W/ex"
if [ -s "$FULL" ]; then
  unzip -q -o "$FULL" -d "$W/ex/full"
  JSR=$(find "$W/ex/full" -maxdepth 2 -name "templates" -type d | head -1 | xargs dirname)
  echo "JSR(完整包)=$JSR"; ls "$JSR"
  XSR="$JSR/frameworks/cocos2d-x"
  echo "XSR=$XSR"; ls "$XSR" | head
else
  unzip -q -o "$W/js.zip" -d "$W/ex/js"
  JSR=$(find "$W/ex/js" -maxdepth 1 -mindepth 1 -type d | head -1)
  echo "JSR=$JSR"
  unzip -q -o "$W/x.zip" -d "$W/ex/x"
  XSR=$(find "$W/ex/x" -maxdepth 1 -mindepth 1 -type d | head -1)
  echo "XSR=$XSR"
  unzip -q -o "$W/d47.zip" -d "$W/ex/deps"
  DSR=$(find "$W/ex/deps" -maxdepth 1 -mindepth 1 -type d | head -1)
  echo "DSR=$DSR"; ls "$DSR"
fi

# ---------------- 3. 组装 ----------------
say "[3/7] 组装工程"
rm -rf "$PROJ"
cp -R "$JSR/templates/js-template-default" "$PROJ"
mkdir -p "$PROJ/frameworks"
rm -rf "$PROJ/frameworks/js-bindings"
cp -R "$JSR/frameworks/js-bindings" "$PROJ/frameworks/js-bindings"
rm -rf "$PROJ/frameworks/js-bindings/cocos2d-x"
cp -R "$XSR" "$PROJ/frameworks/js-bindings/cocos2d-x"
XCX="$PROJ/frameworks/js-bindings/cocos2d-x"

# 第三方预编译库（archive 路线）
if [ ! -s "$FULL" ]; then
  say "[3b/7] 合并第三方预编译库"
  mkdir -p "$XCX/external"
  cp -R "$DSR"/* "$XCX/external/" 2>/dev/null || true
  rm -rf "$XCX/external/fbx-conv"   # 属于 tools，不是 external
  echo "--- external 目录 ---"; ls "$XCX/external" | head -30
  echo "--- ios 预编译库 ---"; find "$XCX/external" -name "*.a" -path "*ios*" | head -20
  # 老模板引用的 cocos2dx/platform/third_party/ios/libraries/libcurl.a：用 external 里的 curl 补
  LIBDIR="$XCX/cocos2dx/platform/third_party/ios/libraries"
  mkdir -p "$LIBDIR"
  for lib in libcurl; do
    src=$(find "$XCX/external" -name "$lib.a" -path "*ios*" | head -1)
    [ -n "$src" ] && cp -v "$src" "$LIBDIR/" || echo "  WARN: $lib.a not found"
  done
fi

say "[3c/7] 关键文件自检"
for f in "$PROJ/frameworks/js-bindings/cocos2d-x/build/cocos2d_libs.xcodeproj/project.pbxproj" \
         "$PROJ/frameworks/js-bindings/bindings/proj.ios_mac/cocos2d_js_bindings.xcodeproj/project.pbxproj" \
         "$PROJ/frameworks/runtime-src/proj.ios_mac/HelloJavascript.xcodeproj/project.pbxproj" \
         "$PROJ/frameworks/js-bindings/cocos2d-x/external/spidermonkey/prebuilt/ios/libjs_static.a" ; do
  [ -e "$f" ] && echo "  OK   $f" || echo "  MISS $f"
done

# ---------------- 4. 打补丁 ----------------
say "[4/7] 适配新 SDK"
# 4.1 UIWebView 桩
STUB="$ROOT/scripts/stub/UIWebViewImpl-ios.mm"
for f in $(find "$XCX/cocos" -name "UIWebViewImpl-ios.mm" 2>/dev/null); do
  cp -v "$STUB" "$f"
done
# UIWebView.mm 若也引用 UIWebView，一并停用（该文件是 iOS 平台别名实现）
for f in $(find "$XCX/cocos" -name "UIWebView.mm" 2>/dev/null); do
  echo "  stub UIWebView.mm -> $f"; cp -v "$STUB" "$f"
done

# 4.2 三个 pbxproj 统一适配
for PBX in "$PROJ/frameworks/runtime-src/proj.ios_mac/HelloJavascript.xcodeproj/project.pbxproj" \
           "$PROJ/frameworks/js-bindings/bindings/proj.ios_mac/cocos2d_js_bindings.xcodeproj/project.pbxproj" \
           "$XCX/build/cocos2d_libs.xcodeproj/project.pbxproj" ; do
  [ -f "$PBX" ] || continue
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
print(('patched ' if s!=o else 'noop ')+p)
PY
done

# ---------------- 5. 构建 ----------------
if [ "${SKIP_BUILD:-0}" = "1" ]; then
  say "[5/7] SKIP_BUILD=1：跳过 xcodebuild，仅验证下载/解包/组装/打补丁"
  echo "--- 组装结果快照 ---"
  find "$PROJ/frameworks/js-bindings/cocos2d-x" -maxdepth 1 | head -20
  echo "--- iOS 静态库清点 ---"
  find "$XCX" -name "*.a" | wc -l
  find "$XCX" -name "*.a" -path "*ios*" | head -15
  echo "SKIP_BUILD DONE"
  exit 0
fi
say "[5/7] xcodebuild"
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
  echo "--- error 汇总（去重）---"
  grep -E "error:" "$LOG" | sed 's/^.*error: //' | sort | uniq -c | sort -rn | head -40
  echo "--- 涉及文件 ---"
  grep -E "error:" "$LOG" | sed 's/:.*//' | sed 's|.*/||' | sort | uniq -c | sort -rn | head -25
  echo "--- 最后 60 行 ---"
  tail -60 "$LOG"
  exit $RC
fi

# ---------------- 6. 打包 ----------------
say "[6/7] 打包 ipa"
APP=$(find /tmp/dd/Build/Products/Release-iphoneos -maxdepth 1 -name "*.app" | head -1)
echo "APP=$APP"
[ -n "$APP" ] || { echo "FAIL 无 .app"; ls /tmp/dd/Build/Products 2>/dev/null; exit 1; }
PKG=/tmp/pkg; rm -rf "$PKG"; mkdir -p "$PKG/Payload"
ditto "$APP" "$PKG/Payload/$(basename "$APP")"
( cd "$PKG" && zip -qry "$OUT/shell36.ipa" Payload )
say "[7/7] 结果"
ls -la "$OUT"
BIN="$PKG/Payload/$(basename "$APP")/$(basename "$APP" .app)"
file "$BIN" 2>/dev/null; lipo -info "$BIN" 2>/dev/null
echo "DONE: $OUT/shell36.ipa"
