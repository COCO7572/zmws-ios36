#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""cocos2d-x 3.6 源码在新 iOS SDK / 新 clang 下的最小必要修补。

用法: python3 patch_engine.py <cocos2d-x 根目录>
每一处都先断言命中次数，命中 0 或 >预期 就报错，避免静默失效。
"""
import os
import re
import sys


def patch(path, subs, required=True):
    if not os.path.isfile(path):
        if required:
            raise SystemExit('MISSING: %s' % path)
        print('  skip(not found) %s' % path)
        return
    s = open(path, encoding='utf-8', errors='replace').read()
    o = s
    for name, pat, rep, cnt in subs:
        s2, n = re.subn(pat, rep, s, flags=re.S)
        if n != cnt:
            raise SystemExit('PATCH FAIL %s [%s]: expect %d hit, got %d' %
                             (os.path.basename(path), name, cnt, n))
        s = s2
        print('  ok %-28s <- %s' % (name, os.path.basename(path)))
    if s != o:
        open(path, 'w', encoding='utf-8').write(s)


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    xcx = sys.argv[1]
    print('[patch_engine] %s' % xcx)

    # 1) AssetsManager: iOS 不支持 system()，换引擎自带删目录
    patch(os.path.join(xcx, 'extensions/assets-manager/AssetsManager.cpp'), [
        ('ios-no-system',
         r'#else\s*\n\s*string command = "rm -r ";\s*\n\s*// Path may include space\.\s*\n'
         r'\s*command \+= "\\"" \+ _storagePath \+ "\\"";\s*\n\s*system\(command\.c_str\(\)\);\s*\n#endif',
         '#else\n'
         '    // iOS SDK: system() 标记为不可用，改用引擎自带删目录\n'
         '    FileUtils::getInstance()->removeDirectory(_storagePath.c_str());\n'
         '#endif',
         1),
        # 同一函数里 WIN32 分支也有一处 system()，iOS 上不参与编译，但一并清掉更保险
        ('ios-no-system-win32',
         r'system\(command\.c_str\(\)\);',
         'FileUtils::getInstance()->removeDirectory(_storagePath.c_str());',
         1),
    ])

    # 2) 老代码里 UIWebView 已在上游用桩替换；这里只做兜底：若桩没生效则替换实现文件
    #    （由 build.sh 负责用 stub 覆盖，此处不重复）

    print('[patch_engine] done')


if __name__ == '__main__':
    sys.exit(main())
