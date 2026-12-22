# -*- coding: utf-8 -*-
"""Lists Russian interface texts without an English translation. Run from the root: python3 tools/check-language.py"""
import glob, io, re, sys
read = lambda p: io.open(p, encoding='utf-8').read()
table = read('Language.swift').split('private let english', 1)[1]
known = set(re.findall(r'"((?:[^"\\]|\\.)*)"\s*:', table))
used = {}
for f in sorted(glob.glob('*.swift')):
    if f != 'Language.swift':
        for m in re.finditer(r'\btr\("((?:[^"\\]|\\.)*)"', read(f)): used.setdefault(m.group(1), f)
missing = [(f, t) for t, f in used.items() if t not in known]
for f, t in missing: print(u'%s: %s' % (f, t))
print('%d texts, %d without a translation, %d translations unused' % (len(used), len(missing), len(known - set(used))))
for t in sorted(known - set(used)): print(u'  unused: ' + t)
sys.exit(1 if missing else 0)
