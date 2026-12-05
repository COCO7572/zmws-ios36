#!/bin/bash
# 探测：把 cocos2d-js v3.6 在 macOS 上编译所需的一切事实一次拿全
set -uo pipefail
cd /tmp
echo "===== [A] 环境 ====="
sw_vers
uname -m
xcodebuild -version
echo "--- SDKs ---"
xcodebuild -showsdks | grep -i iphone
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
echo "SDK=$SDK"
echo "--- UIWebView.h 是否还在 SDK 里（决定要不要 stub）---"
ls "$SDK/System/Library/Frameworks/UIKit.framework/Headers/UIWebView.h" 2>/dev/null && echo "UIWebView.h EXISTS" || echo "UIWebView.h MISSING -> 必须 stub"
echo "--- UIAccelerometer ---"
ls "$SDK/System/Library/Frameworks/UIKit.framework/Headers/UIAccelerometer.h" 2>/dev/null && echo "accel EXISTS" || echo "accel MISSING"

speedtest() {
  local name="$1" url="$2"
  echo "--- speed $name"
  curl -sL --max-time 60 -r 0-10485759 -o /tmp/spd.bin \
    -w "code=%{http_code} got=%{size_download} bps=%{speed_download}\n" "$url" || echo "  failed rc=$?"
}

echo "===== [B] 三个源测速（10MB 分片） ====="
speedtest "cdn-https"  "https://cdn.cocos2d-x.org/cocos2d-js-v3.6.zip"
speedtest "cdn-http"   "http://cdn.cocos2d-x.org/cocos2d-js-v3.6.zip"
speedtest "gh-js-tag"  "https://github.com/cocos2d/cocos2d-js/archive/refs/tags/Cocos2d-JS-v3.6.zip"
speedtest "gh-deps"    "https://github.com/cocos2d/cocos2d-x-3rd-party-libs-bin/archive/v3-deps-47.zip"

echo "===== [C] js-bindings 子模块 cocos2d-html5/cocos2d-x 有哪些 3.6 分支/标签 ====="
git ls-remote --heads --tags https://github.com/cocos2d-html5/cocos2d-x.git 2>&1 | \
  grep -iE "3\.6|3\.7|v3" | head -40
echo "--- heads 全量前 20 ---"
git ls-remote --heads https://github.com/cocos2d-html5/cocos2d-x.git 2>&1 | head -20

echo "===== [D] 官方 CDN 完整包头部 ====="
curl -sIL --max-time 40 "https://cdn.cocos2d-x.org/cocos2d-js-v3.6.zip" | grep -iE "^HTTP|content-length|content-type|last-modified" | tail -6

echo "===== [E] 下载 deps 包（预编译库，CI 侧原生速度） ====="
rm -f d47.zip
curl -L --retry 2 --retry-delay 3 --max-time 600 -o d47.zip \
  "https://github.com/cocos2d/cocos2d-x-3rd-party-libs-bin/archive/v3-deps-47.zip" \
  -w "deps code=%{http_code} size=%{size_download}\n"
ls -la d47.zip
rm -rf dx; mkdir -p dx
unzip -q -o d47.zip -d dx
DR=$(find dx -maxdepth 1 -mindepth 1 -type d | head -1)
echo "DEPS_ROOT=$DR"
echo "--- deps 顶层 ---"
ls "$DR"
echo "--- deps 二级（各平台目录） ---"
for d in "$DR"/*/; do echo "  $d"; ls "$d" 2>/dev/null | head -8 | sed 's/^/      /'; done
echo "--- deps 里的 .a 总数 ---"
find dx -name "*.a" | wc -l
echo "--- deps 中的 ios 预编译库 ---"
find dx -name "*.a" -path "*ios*" | head -40
echo "--- spidermonkey ---"
find dx -path "*spidermonkey*" | head -20
echo "--- 是否有 cocos2dx/platform/third_party 类似结构 ---"
find dx -maxdepth 3 -type d -name "third_party" | head
find dx -maxdepth 3 -type d -name "libraries" | head

echo "===== [F] 下载 cocos2d-js v3.6 源码 archive ====="
rm -f js.zip
curl -L --retry 2 --retry-delay 3 --max-time 900 -o js.zip \
  "https://github.com/cocos2d/cocos2d-js/archive/refs/tags/Cocos2d-JS-v3.6.zip" \
  -w "js code=%{http_code} size=%{size_download}\n"
ls -la js.zip
rm -rf jsx; mkdir -p jsx
unzip -q -o js.zip -d jsx
JSR=$(find jsx -maxdepth 1 -mindepth 1 -type d | head -1)
echo "JS_ROOT=$JSR"
echo "--- js 顶层 ---"; ls "$JSR"
echo "--- frameworks ---"; ls "$JSR/frameworks"
echo "--- js-bindings ---"; ls "$JSR/frameworks/js-bindings" 2>/dev/null
echo "--- js-bindings/bindings ---"; ls "$JSR/frameworks/js-bindings/bindings" 2>/dev/null
echo "--- js-bindings/external ---"; ls "$JSR/frameworks/js-bindings/external" 2>/dev/null
echo "--- templates ---"; ls "$JSR/templates"
echo "--- 模板工程 ---"; ls -R "$JSR/templates/js-template-default" | head -60

PBX="$JSR/templates/js-template-default/frameworks/runtime-src/proj.ios_mac/HelloJavascript.xcodeproj/project.pbxproj"
echo "--- pbxproj 存在? ---"; ls -la "$PBX" 2>/dev/null || echo MISSING
echo "--- pbxproj 所有相对路径引用（../ 开头）---"
grep -oE 'path = \.\./[^;]*;' "$PBX" 2>/dev/null | sort -u
echo "--- pbxproj 中 name/path 引用 libcurl ---"
grep -oE '[^ =]*libcurl[^ ;]*' "$PBX" 2>/dev/null | sort -u
echo "--- 模板里的 scheme ---"
find "$JSR/templates/js-template-default" -name "*.xcscheme" | head -10

echo "===== [G] 结构比对：模板引用 vs 实际可得 ====="
echo "模板要求: frameworks/js-bindings/cocos2d-x  （cocos2d-js archive 里是空子模块）"
ls "$JSR/frameworks/js-bindings/cocos2d-x" 2>/dev/null | head || echo "  空/不存在 -> 需外部补齐"
echo "deps 包是否含 cocos2dx/platform/third_party/ios/libraries/libcurl.a:"
find dx -name "libcurl.a" | head

echo "===== PROBE DONE ====="
