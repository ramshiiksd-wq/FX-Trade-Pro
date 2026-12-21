#!/usr/bin/env bash
# Compiles the NEWS block of the EA (between the v3.61 markers) as C++ against a simulated broker. Needs g++ and python3.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; T="$(mktemp -d)"
python3 - "$HERE/../../XAUGoldPro_Bridge_v3.mq5" "$T/nw.inc" <<'P'
import re,sys
s=open(sys.argv[1],encoding='utf-8').read(); b=s[s.index('double NlNewSL('):s.index('void BeAllManage()\n{')]+s[s.index('#define NW_MAX 3'):]
b=re.sub(r'string (rows|p)\[\];',r'std::vector<string> \1;',b)
open(sys.argv[2],'w').write(b)
P
g++ -std=c++17 -w -I"$T" -o "$T/n" "$HERE/main.cpp" && "$T/n"
