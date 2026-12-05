#!/bin/bash
# 组装 cocos2d-js v3.6 的 iOS 工程并编译，产出未签名 ipa
#   主源：官方完整包 cocos2d-js-v3.6.zip（含 templates + js-bindings + 完整 cocos2d-x + plugin）
#   补源：v3-deps-47（补齐 external 下的 iOS 预编译 .a）
#   兜底：cocos2d-x 3.6 archive / plugin-x（仅当完整包缺内容时）
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
W=/tmp/w
PROJ=/tmp/proj
OUT="$ROOT/out"
LOG=/tmp/build.log
mkdir -p "$W" "$OUT"
cd "$W"

say(){ echo; echo "===== $* ====="; }
get(){
  local url="$1" out="$2" min="$3" alt="${4:-}"
  if [ -s "$out" ]; then
    local sz; sz=$(wc -c <"$out"); [ "$sz" -ge "$min" ] && { echo "  cached $out ($sz)"; return 0; }
  fi
  for U in "$url" ${alt:+"$alt"}; do
    echo "  fetch $U"
    curl -sL --retry 3 --retry-delay 4 --max-time 1800 -o "$out" "$U" || echo "  curl rc=$?"
    local sz; sz=$(wc -c <"$out" 2>/dev/null || echo 0)
    echo "  got $sz bytes"
    [ "$sz" -ge "$min" ] && return 0
    rm -f "$out"
  done
  return 1
}

# ---------------- 1. 取源 ----------------
say "[1/6] 取 cocos2d-js v3.6 官方完整包"
get "https://cdn.cocos2d-x.org/cocos2d-js-v3.6.zip" "$W/js.zip" 300000000 \
    "https://github.com/cocos2d/cocos2d-js/archive/refs/tags/Cocos2d-JS-v3.6.zip" || { echo "FAIL: js 源"; exit 1; }

say "[2/6] 取第三方预编译库 v3-deps-47"
get "https://github.com/cocos2d/cocos2d-x-3rd-party-libs-bin/archive/v3-deps-47.zip" "$W/d47.zip" 40000000 || { echo "FAIL: deps 源"; exit 1; }

# ---------------- 2. 解包 ----------------
say "[3/6] 解包并检查结构"
rm -rf "$W/ex"; mkdir -p "$W/ex"
unzip -q -o "$W/js.zip" -d "$W/ex/js"
JSR=$(find "$W/ex/js" -maxdepth 2 -name "templates" -type d | head -1 | xargs dirname)
echo "JSR=$JSR"
echo "--- frameworks ---"; ls "$JSR/frameworks"
echo "--- js-bindings ---"; ls "$JSR/frameworks/js-bindings"
XCX_SRC="$JSR/frameworks/js-bindings/cocos2d-x"
echo "--- 完整包内 cocos2d-x ---"; ls "$XCX_SRC" | head -25
echo "--- plugin/jsbindings ---"; ls "$XCX_SRC/plugin/jsbindings" 2>/dev/null | head
echo "--- build/cocos2d_libs.xcodeproj ---"; ls "$XCX_SRC/build/cocos2d_libs.xcodeproj" 2>/dev/null | head -3 || echo "  NO"

unzip -q -o "$W/d47.zip" -d "$W/ex/deps"
DSR=$(find "$W/ex/deps" -maxdepth 1 -mindepth 1 -type d | head -1)
echo "DSR=$DSR"
echo "--- deps ios .a 数 ---"; find "$DSR" -path "*prebuilt/ios*" -name "*.a" | wc -l

# 兜底：完整包如果缺 cocos2d-x，则用 archive 补
XBUNDLED=1
if [ ! -d "$XCX_SRC/build/cocos2d_libs.xcodeproj" ]; then
  XBUNDLED=0
  say "[3b/6] 完整包缺 cocos2d-x，回退 archive"
  get "https://github.com/cocos2d/cocos2d-x/archive/refs/tags/cocos2d-x-3.6.zip" "$W/x.zip" 40000000 || { echo "FAIL: x 源"; exit 1; }
  unzip -q -o "$W/x.zip" -d "$W/ex/x"
  XCX_SRC=$(find "$W/ex/x" -maxdepth 1 -mindepth 1 -type d | head -1)
  echo "XCX_SRC(archive)=$XCX_SRC"
fi

# ---------------- 3. 组装 ----------------
say "[4/6] 组装工程"
rm -rf "$PROJ"
cp -R "$JSR/templates/js-template-default" "$PROJ"
mkdir -p "$PROJ/frameworks"
rm -rf "$PROJ/frameworks/js-bindings"
cp -R "$JSR/frameworks/js-bindings" "$PROJ/frameworks/js-bindings"
XCX="$PROJ/frameworks/js-bindings/cocos2d-x"
if [ "$XBUNDLED" = "0" ]; then
  rm -rf "$XCX"; cp -R "$XCX_SRC" "$XCX"
fi

say "[4b/6] 合并 deps 预编译库到 external"
echo "  合并前 external ios .a: $(find "$XCX/external" -path '*prebuilt/ios*' -name '*.a' 2>/dev/null | wc -l)"
cp -R "$DSR"/* "$XCX/external/" 2>/dev/null || true
rm -rf "$XCX/external/fbx-conv"
echo "  合并后 external ios .a: $(find "$XCX/external" -path '*prebuilt/ios*' -name '*.a' 2>/dev/null | wc -l)"
# spidermonkey 的 iOS 预编译库只存在于 js-bindings/external 下，引擎按 external/spidermonkey 引用
JSEXT="$PROJ/frameworks/js-bindings/external/spidermonkey"
if [ -d "$JSEXT" ]; then
  mkdir -p "$XCX/external/spidermonkey"
  cp -R "$JSEXT/." "$XCX/external/spidermonkey/"
  echo "  merged js-bindings/external/spidermonkey -> cocos2d-x/external/spidermonkey"
  echo "  其中 ios prebuilt: $(find "$XCX/external/spidermonkey" -path '*prebuilt/ios*' -name '*.a' 2>/dev/null | wc -l)"
fi
echo "--- spidermonkey ios prebuilt ---"
find "$XCX/external/spidermonkey" -path "*prebuilt/ios*" -name "*.a" 2>/dev/null | head -3 || true

# 老模板硬编码引用 cocos2dx/platform/third_party/ios/libraries/*.a，按名字回填（优先 ios）
LIBDIR="$XCX/cocos2dx/platform/third_party/ios/libraries"
mkdir -p "$LIBDIR"
for lib in libcurl libpng libjpeg libtiff libwebp libfreetype libwebsockets libchipmunk; do
  src=$(find "$XCX/external" -path "*prebuilt/ios*" -name "$lib.a" | head -1)
  [ -n "$src" ] && { cp "$src" "$LIBDIR/" && echo "  backfill $lib.a"; } || echo "  (skip) $lib.a"
done

say "[4c/6] 关键文件自检"
for f in \
  "$XCX/build/cocos2d_libs.xcodeproj/project.pbxproj" \
  "$PROJ/frameworks/js-bindings/bindings/proj.ios_mac/cocos2d_js_bindings.xcodeproj/project.pbxproj" \
  "$PROJ/frameworks/runtime-src/proj.ios_mac/HelloJavascript.xcodeproj/project.pbxproj" \
  "$XCX/external/spidermonkey/prebuilt/ios/libjs_static.a" \
  "$LIBDIR/libcurl.a" ; do
  [ -e "$f" ] && echo "  OK   ${f#$PROJ/}" || echo "  MISS ${f#$PROJ/}"
done

say "[4d/6] 引用完整性 + arm64 切片"
python3 "$ROOT/scripts/check_refs.py" \
  "$PROJ/frameworks/runtime-src/proj.ios_mac/HelloJavascript.xcodeproj/project.pbxproj" "$PROJ" 2>&1 | head -30 || true
python3 "$ROOT/scripts/check_refs.py" \
  "$PROJ/frameworks/js-bindings/bindings/proj.ios_mac/cocos2d_js_bindings.xcodeproj/project.pbxproj" "$PROJ" 2>&1 | grep -vE "System/Library|usr/lib|\.app$|\.a$" | head -25 || true
echo "--- LIBDIR arm64 校验 ---"
python3 - "$LIBDIR" <<'PY'
import os,struct,sys
d=sys.argv[1]
for f in sorted(os.listdir(d)):
    if not f.endswith('.a'): continue
    b=open(os.path.join(d,f),'rb').read(8+20*8)
    m=struct.unpack('>I',b[:4])[0]; arch=[]
    if m in (0xcafebabe,0xbebafeca):
        n=struct.unpack('>I',b[4:8])[0]
        for i in range(n):
            ct=struct.unpack('>i',b[8+i*20:12+i*20])[0]
            arch.append({7:'i386',12:'armv7',0x0100000c:'arm64',0x01000007:'x86_64'}.get(ct,hex(ct)))
    print('  %-18s %-42s %s' % (f, ','.join(arch), 'OK' if 'arm64' in arch else 'NO-ARM64'))
PY

# ---------------- 4. 打补丁 ----------------
say "[5/6] 适配新 SDK"
# 引擎源码级修补：AssetsManager 里的 system() 在 iOS SDK 不可用
python3 "$ROOT/scripts/patch_engine.py" "$XCX" || { echo "FAIL: patch_engine"; exit 1; }
# 原生探针：AppController 全步骤写盘 + 屏幕日志面板 + 崩溃信号捕获（排查 iOS 26 黑屏/闪退）
python3 "$ROOT/scripts/patch_native_probe.py" "$PROJ" || { echo "FAIL: patch_native_probe"; exit 1; }
STUB="$ROOT/scripts/stub/UIWebViewImpl-ios.mm"
if [ -f "$STUB" ]; then
  for f in $(find "$XCX/cocos" -name "UIWebViewImpl-ios.mm" 2>/dev/null); do cp -v "$STUB" "$f"; done
  for f in $(find "$XCX/cocos" -name "UIWebView.mm" 2>/dev/null); do cp -v "$STUB" "$f"; done
fi
for PBX in "$PROJ/frameworks/runtime-src/proj.ios_mac/HelloJavascript.xcodeproj/project.pbxproj" \
           "$PROJ/frameworks/js-bindings/bindings/proj.ios_mac/cocos2d_js_bindings.xcodeproj/project.pbxproj" \
           "$XCX/build/cocos2d_libs.xcodeproj/project.pbxproj" ; do
  [ -f "$PBX" ] || continue
  python3 - "$PBX" <<'PY'
import os,re,sys
p=sys.argv[1]; s=open(p,encoding='utf-8',errors='replace').read(); o=s
DEP=os.environ.get('IOS_MIN','12.0')
s=re.sub(r'IPHONEOS_DEPLOYMENT_TARGET = [0-9.]+;','IPHONEOS_DEPLOYMENT_TARGET = %s;'%DEP,s)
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
  du -sh "$PROJ"
  echo "SKIP_BUILD DONE"
  exit 0
fi
say "[6/6] xcodebuild"
cd "$PROJ/frameworks/runtime-src/proj.ios_mac"
xcodebuild -list -project HelloJavascript.xcodeproj 2>&1 | head -30 || true
SCHEME=$(xcodebuild -list -project HelloJavascript.xcodeproj 2>/dev/null | awk '/Schemes:/{f=1;next} f&&NF{print; exit}' | xargs)
[ -n "${SCHEME:-}" ] || SCHEME="HelloJavascript iOS"
echo "SCHEME=[$SCHEME]"

set +e
# 模板 pbxproj 未把第三方预编译库加入 Link 列表，导致 chipmunk/tiff/webp/png/jpeg 等符号 undefined。
# 这些 .a 已回填到 LIBDIR，直接以绝对路径传给链接器（按需拉取成员）。
LDF_EXTRA=""
for lib in libchipmunk libtiff libwebp libpng libjpeg libcurl libfreetype libwebsockets; do
  f="$LIBDIR/$lib.a"
  [ -f "$f" ] && LDF_EXTRA="$LDF_EXTRA $f"
done
echo "LDF_EXTRA=$LDF_EXTRA"

xcodebuild -project HelloJavascript.xcodeproj -scheme "$SCHEME" \
  -configuration Release -sdk iphoneos -derivedDataPath /tmp/dd \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO EXPANDED_CODE_SIGN_IDENTITY="" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO ENABLE_BITCODE=NO \
  CLANG_CXX_LANGUAGE_STANDARD="gnu++11" GCC_C_LANGUAGE_STANDARD="gnu99" \
  OTHER_LDFLAGS="\$(inherited) $LDF_EXTRA" \
  build 2>&1 | tee "$LOG"
RC=${PIPESTATUS[0]}
set -e 2>/dev/null || true
if [ $RC -ne 0 ]; then
  say "构建失败 rc=$RC"
  echo "--- error 汇总 ---"
  grep -E "error:" "$LOG" | sed 's/^.*error: //' | sort | uniq -c | sort -rn | head -40
  echo "--- 出错文件 TOP ---"
  grep -E "error:" "$LOG" | sed 's/:.*//' | sed 's|.*/||' | sort | uniq -c | sort -rn | head -25
  echo "--- 最后 60 行 ---"; tail -60 "$LOG"
  exit $RC
fi

say "[6b] 打包 ipa"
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
