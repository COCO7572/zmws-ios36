#!/usr/bin/env python3
# 静态检查：pbxproj 引用的文件是否真的在工程树里
# 用法: check_refs.py <project.pbxproj> <工程根目录>
import os
import re
import sys

pbx, root = sys.argv[1], sys.argv[2]
s = open(pbx, encoding='utf-8', errors='replace').read()

m = re.search(r'/\* Begin PBXFileReference section \*/(.*?)/\* End PBXFileReference section \*/', s, re.S)
seg = m.group(1) if m else s

refs = set()
for mm in re.finditer(r'path\s*=\s*("(?:[^"\\]|\\.)*"|[^;]+);', seg):
    p = mm.group(1).strip()
    if p.startswith('"'):
        p = p[1:-1]
    if p and p not in ('.', '..'):
        refs.add(p)

# 建一次 basename 索引，避免每个 ref 都 walk
index = set()
for dp, dns, fns in os.walk(root):
    for x in fns:
        index.add(x)
    for x in dns:
        index.add(x)

missing = []
for p in sorted(refs):
    base = os.path.basename(p.rstrip('/'))
    if not base:
        continue
    if base not in index:
        missing.append(p)

print('[check_refs] %s' % os.path.basename(os.path.dirname(os.path.dirname(pbx))))
print('  refs=%d  missing=%d' % (len(refs), len(missing)))
for x in missing[:80]:
    print('  MISS %s' % x)
