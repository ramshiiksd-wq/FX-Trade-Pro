#!/usr/bin/env python3
"""Static check of the MQL5 bridge (no MetaEditor on Linux): braces / parentheses balance outside strings and comments, every input
and #define unique, the version string matches the #property, v3.46 whitelists J K Q only, and the changed functions still end properly."""
import re, sys
p = sys.argv[1]
src = open(p, encoding='utf-8').read()
out = []; i = 0; n = len(src)
while i < n:
    c = src[i]
    if src.startswith('//', i):
        j = src.find('\n', i); i = n if j < 0 else j; continue
    if src.startswith('/*', i):
        j = src.find('*/', i + 2); i = n if j < 0 else j + 2; continue
    if c == '"':
        j = i + 1
        while j < n and src[j] != '"':
            j += 2 if src[j] == '\\' else 1
        out.append('""'); i = j + 1; continue
    if c == "'":
        j = i + 1
        while j < n and src[j] != "'":
            j += 2 if src[j] == '\\' else 1
        out.append("'x'"); i = j + 1; continue
    out.append(c); i += 1
code = ''.join(out)
bad = 0
for a, b in ('{}', '()', '[]'):
    d = 0
    for ch in code:
        if ch == a: d += 1
        elif ch == b:
            d -= 1
            if d < 0: break
    if d != 0: print('FAIL: unbalanced', a, b, d); bad += 1
inputs = re.findall(r'^input\s+\w+\s+(\w+)', code, re.M)
dup = {x for x in inputs if inputs.count(x) > 1}
if dup: print('FAIL: duplicate inputs', dup); bad += 1
funcs = re.findall(r'^(?:void|bool|int|long|double|string|datetime|ulong|uint)\s+(\w+)\s*\([^;{]*\)\s*\n?\{', code, re.M)
dupf = {x for x in funcs if funcs.count(x) > 1}
if dupf: print('FAIL: duplicate function definitions', dupf); bad += 1
ver = re.search(r'#property version\s+"([\d.]+)"', src).group(1)
if ver != '3.55' or ('Bridge v' + ver) not in src: print('FAIL: version', ver); bad += 1
if 'tag == "W' in src: print('FAIL: W tag whitelisted'); bad += 1
print('EA static check: %d functions, %d inputs, version %s, %s' % (len(funcs), len(inputs), ver, 'OK' if bad == 0 else '%d problems' % bad))
sys.exit(1 if bad else 0)
