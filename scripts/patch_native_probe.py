#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把原生探针装进 iOS 模板工程。
1) 用 stub/AppController_probe.mm 覆盖模板的 AppController.mm（原生日志 + 屏幕日志面板 + 崩溃捕获）
2) 在 AppDelegate.cpp 里给 jsb_boot.js / main.js 两步加日志与返回值判断
用法: patch_native_probe.py <PROJ>
"""
import io
import os
import shutil
import sys

MARK = "/*PS_NATIVE_PROBE*/"


def patch_appdelegate(path):
    s = io.open(path, encoding="utf-8", errors="replace").read()
    if MARK in s:
        print("  skip (already patched):", path)
        return True
    orig = s

    if "#include" not in s:
        print("  !! no #include in", path)
        return False

    # 1) 声明 PSLog（C 链接，定义在 AppController_probe.mm）
    s = s.replace(
        "#include \"AppDelegate.h\"",
        "#include \"AppDelegate.h\"\n" + MARK + "\nextern \"C\" void PSLog(const char *msg);",
        1,
    )

    # 2) jsb_boot.js 前后
    a = 'sc->runScript("script/jsb_boot.js");'
    if s.count(a) != 1:
        print("  !! jsb_boot marker count=%d" % s.count(a))
        return False
    s = s.replace(a, 'PSLog("AppDelegate: before jsb_boot.js");\n    ' + a +
                  '\n    PSLog("AppDelegate: after jsb_boot.js");', 1)

    # 3) main.js 前后 + 返回值
    b = 'ScriptingCore::getInstance()->runScript("main.js");'
    if s.count(b) != 1:
        print("  !! main.js marker count=%d" % s.count(b))
        return False
    s = s.replace(
        b,
        'PSLog("AppDelegate: before main.js");\n'
        '    { bool psOk = ScriptingCore::getInstance()->runScript("main.js");\n'
        '      PSLog(psOk ? "AppDelegate: main.js OK (returned true)"\n'
        '                 : "AppDelegate: main.js FALSE (js threw / file missing)"); }',
        1,
    )

    if s == orig:
        print("  !! no change")
        return False
    io.open(path, "w", encoding="utf-8", newline="\n").write(s)
    print("  patched AppDelegate.cpp (+%d bytes)" % (len(s) - len(orig)))
    return True


def main():
    if len(sys.argv) < 2:
        print("usage: patch_native_probe.py <PROJ>")
        return 2
    proj = sys.argv[1]
    here = os.path.dirname(os.path.abspath(__file__))

    appdele = os.path.join(proj, "frameworks/runtime-src/Classes/AppDelegate.cpp")
    ctrl = os.path.join(proj, "frameworks/runtime-src/proj.ios_mac/ios/AppController.mm")
    stub = os.path.join(here, "stub/AppController_probe.mm")

    for p in (appdele, ctrl):
        if not os.path.isfile(p):
            print("MISS", p)
            return 1
    if not os.path.isfile(stub):
        print("MISS stub", stub)
        return 1

    shutil.copyfile(stub, ctrl)
    print("  replaced AppController.mm (%d bytes)" % os.path.getsize(ctrl))

    ok = patch_appdelegate(appdele)
    print("native probe:", "OK" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
