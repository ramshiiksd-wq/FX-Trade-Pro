#!/usr/bin/env python3
"""Strict MQL5 lexical + symbol scan (stand-in for MetaEditor when it cannot run).
Checks: malformed string/char literals, unterminated strings/comments, bracket balance,
adjacent string tokens ("" x ") that MQL5 would read as undeclared identifiers,
identifiers used but never declared, functions called but never defined, duplicate inputs/functions/globals.
usage: mq5_lint.py file.mq5 [--list-unknown]
"""
import re, sys
src = open(sys.argv[1], encoding='utf-8', errors='replace').read()
errs = []
# ---- tokenizer (comment/string aware) ----
toks = []   # (kind, text, line)
i, n, line = 0, len(src), 1
while i < n:
    c = src[i]
    if c == '\n': line += 1; i += 1; continue
    if c in ' \t\r': i += 1; continue
    if src.startswith('//', i):
        j = src.find('\n', i); i = n if j < 0 else j; continue
    if src.startswith('/*', i):
        j = src.find('*/', i + 2)
        if j < 0: errs.append((line, 'unterminated /* comment')); break
        line += src.count('\n', i, j); i = j + 2; continue
    if c == '#':
        j = i
        while j < n and src[j] != '\n':
            if src[j] == '\\' and j + 1 < n and src[j+1] == '\n': j += 1; line += 1
            j += 1
        toks.append(('pp', src[i:j], line)); i = j; continue
    if c == '"':
        j = i + 1; ok = False
        while j < n:
            if src[j] == '\\': j += 2; continue
            if src[j] == '\n': break
            if src[j] == '"': ok = True; break
            j += 1
        if not ok: errs.append((line, 'unterminated string literal: ' + src[i:i+60].split('\n')[0]))
        toks.append(('str', src[i:j+1], line)); i = j + 1; continue
    if c == "'":
        j = i + 1
        while j < n and src[j] != "'" and src[j] != '\n':
            j += 2 if src[j] == '\\' else 1
        if j >= n or src[j] != "'": errs.append((line, 'bad char literal'))
        toks.append(('chr', src[i:j+1], line)); i = j + 1; continue
    m = re.match(r'[A-Za-z_][A-Za-z_0-9]*', src[i:])
    if m: toks.append(('id', m.group(), line)); i += m.end(); continue
    m = re.match(r'0[xX][0-9a-fA-F]+|\d+\.?\d*(?:[eE][+-]?\d+)?[fFlLuU]*|\.\d+(?:[eE][+-]?\d+)?', src[i:])
    if m and m.group(): toks.append(('num', m.group(), line)); i += m.end(); continue
    toks.append(('op', c, line)); i += 1
# ---- adjacent literal / id-after-string checks ----
for k in range(len(toks) - 1):
    a, b = toks[k], toks[k+1]
    if a[0] == 'str' and b[0] == 'id' and b[2] == a[2]:
        errs.append((a[2], 'identifier directly after string literal (lost escaping?): %s %s' % (a[1][:40], b[1])))
    if a[0] == 'id' and b[0] == 'str' and b[2] == a[2] and a[1] not in ('return','case','else','in','Print','print','input','sinput','string','const'):
        # identifier followed by string with no operator: suspicious
        errs.append((a[2], 'string literal directly after identifier: %s %s' % (a[1], b[1][:40])))
    if a[0] == 'str' and b[0] == 'str' and a[2] == b[2]:
        errs.append((a[2], 'two adjacent string literals (MQL5 does not concatenate): %s %s' % (a[1][:30], b[1][:30])))
# ---- bracket balance with positions ----
st = []
pairs = {')': '(', ']': '[', '}': '{'}
for kind, t, ln in toks:
    if kind != 'op': continue
    if t in '([{': st.append((t, ln))
    elif t in ')]}':
        if not st or st[-1][0] != pairs[t]: errs.append((ln, 'unbalanced ' + t)); st = []; break
        st.pop()
if st: errs.append((st[-1][1], 'unclosed ' + st[-1][0]))
# ---- declarations ----
KW = set('''if else for while do switch case default break continue return true false NULL void int uint long ulong short ushort char uchar bool double float string datetime color
 class struct enum union const static input sinput extern virtual private public protected template typename new delete this sizeof typedef operator
 input_ input_group
 '''.split())
TYPES = set('void int uint long ulong short ushort char uchar bool double float string datetime color'.split())
ids = [(t, ln) for k, t, ln in toks if k == 'id']
user_types = set()
for idx, (k, t, ln) in enumerate(toks):
    if k == 'id' and t in ('struct', 'class', 'enum') and idx + 1 < len(toks) and toks[idx+1][0] == 'id':
        user_types.add(toks[idx+1][1])
alltypes = TYPES | user_types | set('MqlTradeRequest MqlTradeResult MqlRates MqlTick MqlDateTime MqlTradeCheckResult CTrade CPositionInfo CSymbolInfo COrderInfo CHistoryOrderInfo CDealInfo'.split())
declared = set(); funcs = {}; calls = []; inputs = {}; decl_ev = []
depth = 0; pdepth = 0
n_t = len(toks)
for idx, (k, t, ln) in enumerate(toks):
    if k == 'op':
        if t == '{': depth += 1
        elif t == '}': depth -= 1
        continue
    if k != 'id': continue
    nxt = toks[idx+1] if idx + 1 < n_t else None
    prv = toks[idx-1] if idx > 0 else None
    # declaration: <type> [*&] name
    if prv and prv[0] == 'id' and (prv[1] in alltypes) and t not in KW:
        declared.add(t); decl_ev.append((idx, t))
        if nxt and nxt[1] == '(' and depth == 0: funcs.setdefault(t, []).append(ln)
    elif prv and prv[0] == 'op' and prv[1] in '&*' and idx >= 2 and toks[idx-2][0] == 'id' and toks[idx-2][1] in alltypes and t not in KW:
        declared.add(t); decl_ev.append((idx, t))
    if prv and prv[0] == 'id' and prv[1] in ('struct','class','enum') : declared.add(t)
    if prv and prv[0] == 'id' and prv[1] in ('input','sinput'):
        pass
# multi-declarator pass: <type> a = x, b[], c;
def is_type(t): return t in alltypes or t.startswith('ENUM_') or (t.startswith('Mql')) or (t[:1]=='C' and t[1:2].isupper() and not t.isupper())
for idx, (k, t, ln) in enumerate(toks):
    if k == 'id' and is_type(t) and idx + 1 < n_t:
        j = idx + 1
        while j < n_t and toks[j][1] in ('*', '&'): j += 1
        if j >= n_t or toks[j][0] != 'id' or toks[j][1] in KW: continue
        declared.add(toks[j][1]); decl_ev.append((j, toks[j][1]))
        if toks[j+1][1] == '(':
            funcs.setdefault(toks[j][1], []).append(toks[j][2]); continue
        d = 0; j += 1
        while j < n_t:
            x = toks[j][1]
            if x in '([{' and toks[j][0]=='op': d += 1
            elif x in ')]}' and toks[j][0]=='op':
                d -= 1
                if d < 0: break
            elif d == 0 and x == ';': break
            elif d == 0 and x == ',' :
                m = j + 1
                while m < n_t and toks[m][1] in ('*','&'): m += 1
                if toks[m][0] == 'id': declared.add(toks[m][1]); decl_ev.append((m, toks[m][1]))
            j += 1
# inputs: lines starting with 'input'
for idx, (k, t, ln) in enumerate(toks):
    if k == 'id' and t in ('input', 'sinput') and idx + 2 < n_t:
        j = idx + 1
        while toks[j][1] in ('const',): j += 1
        name = toks[j+1][1]
        if name in inputs: errs.append((ln, 'duplicate input %s (first at line %d)' % (name, inputs[name])))
        inputs[name] = ln; declared.add(name)
# enum members
for idx, (k, t, ln) in enumerate(toks):
    if k == 'id' and t == 'enum':
        j = idx + 1
        while toks[j][1] != '{': j += 1
        j += 1
        want = True
        while toks[j][1] != '}':
            if toks[j][0] == 'id' and want: declared.add(toks[j][1]); want = False
            if toks[j][1] == ',': want = True
            j += 1
# #define names
defs = set()
for k, t, ln in toks:
    if k == 'pp':
        m = re.match(r'#\s*define\s+([A-Za-z_]\w*)', t)
        if m: defs.add(m.group(1))
declared |= defs
for name, lns in funcs.items():
    pass
# duplicate function definitions (same name, same param-signature text)
sigs = {}
for idx, (k, t, ln) in enumerate(toks):
    if k == 'id' and depth == 0 and t in funcs and toks[idx+1][1] == '(' and idx > 0 and toks[idx-1][1] in alltypes:
        # find ) and then {
        j = idx + 1; d = 0
        while True:
            if toks[j][1] == '(': d += 1
            elif toks[j][1] == ')':
                d -= 1
                if d == 0: break
            j += 1
        if toks[j+1][1] == '{':
            sig = t + ''.join(x[1] for x in toks[idx+1:j+1])
            if sig in sigs: errs.append((ln, 'duplicate function definition %s (first line %d)' % (t, sigs[sig])))
            sigs[sig] = ln
# ---- function scopes ----
ranges = []   # (start_tok, end_tok)
d = 0; start_prev = 0; open_i = None; skip_to = 0
for idx, (k, t, ln) in enumerate(toks):
    if k == 'op' and t == '{' and d == 0 and idx > 0 and toks[idx-1][1] == '=':
        init_d = 1; j = idx + 1
        while init_d:
            if toks[j][1] == '{' and toks[j][0] == 'op': init_d += 1
            elif toks[j][1] == '}' and toks[j][0] == 'op': init_d -= 1
            j += 1
        skip_to = j; continue
    if idx < skip_to: continue
    if k == 'op' and t == '{':
        if d == 0: open_i = idx; seg_start = start_prev
        d += 1
    elif k == 'op' and t == '}':
        d -= 1
        if d == 0:
            ranges.append((seg_start, idx)); start_prev = idx + 1
    elif k == 'op' and t == ';' and d == 0: start_prev = idx + 1
    elif k == 'pp' and d == 0: start_prev = idx + 1
def owner(idx):
    for a, b in ranges:
        if a <= idx <= b: return (a, b)
    return None
glob_decl = set(); loc_decl = {}
for idx, nm in decl_ev:
    o = owner(idx)
    # top-level struct/class/enum bodies and function signatures: a decl in a range whose head is a class/struct is global
    head = toks[o[0]:o[0]+3] if o else []
    if o is None or any(h[1] in ('struct','class','enum') for h in head): glob_decl.add(nm)
    else: loc_decl.setdefault(o, set()).add(nm)
glob_decl |= defs | set(inputs) | user_types
# enum members + function names global
for idx, (k, t, ln) in enumerate(toks):
    if k == 'id' and t == 'enum':
        j = idx + 1
        while toks[j][1] != '{': j += 1
        j += 1
        while toks[j][1] != '}':
            if toks[j][0] == 'id': glob_decl.add(toks[j][1])
            j += 1
glob_decl |= set(funcs)
# ---- usage ----
# Builtin names: anything that is an MQL5 API (ALLCAPS constants / known-prefixed functions) is whitelisted by pattern; the rest is reported.
BUILTIN_RE = re.compile(r'^(CryptEncode|EnumToString|_Symbol|iADX|iSAR|iStochastic|iMACD|Symbol|Account|Terminal|MQL|Order|Position|History|Deal|iMA|iATR|iRSI|iBands|iCustom|iHigh|iLow|iOpen|iClose|iTime|iVolume|iBars|iHighest|iLowest|iBarShift|CopyRates|CopyTime|CopyOpen|CopyHigh|CopyLow|CopyClose|CopyBuffer|CopyTickVolume|Time|Math|String|Struct|Array|Char|Short|Int|Double|File|Global|Print|Alert|Comment|Sleep|Event|GetLastError|ResetLastError|IndicatorRelease|WebRequest|Seconds|TimeCurrent|TimeLocal|TimeGMT|TimeToString|TimeToStruct|StructToTime|StringToTime|StringFormat|NormalizeDouble|DoubleToString|IntegerToString|StringToDouble|StringToInteger|StringLen|StringFind|StringSubstr|StringReplace|StringTrim|StringSplit|StringToLower|StringToUpper|StringGetCharacter|StringSetCharacter|StringAdd|StringConcatenate|StringCompare|StringInit|StringBufferLen|StringFill|ShortToString|CharToString|StringToCharArray|CharArrayToString|ArrayResize|ArraySize|ArrayCopy|ArrayFree|ArrayInitialize|ArraySetAsSeries|ArrayGetAsSeries|ArrayRange|ArrayMaximum|ArrayMinimum|ArraySort|ArrayBsearch|ArrayRemove|ArrayInsert|ArrayFill|ArrayReverse|ArrayIsDynamic|ArrayIsSeries|ArrayIsDynamic|MathAbs|MathMax|MathMin|MathSqrt|MathPow|MathFloor|MathCeil|MathRound|MathMod|MathLog|MathLog10|MathExp|MathSin|MathCos|MathTan|MathArctan|MathIsValidNumber|MathRand|MathSrand|NormalizeDouble|ChartID|Chart|ObjectCreate|Object|Expert|SendFTP|SendMail|SendNotification|PlaySound|Period|Digits|Point|Bid|Ask|Bars|iTickVolume|iRealVolume|iSpread|ObjectsTotal|ObjectsDelete|ObjectDelete|ObjectFind|ObjectName|ObjectGetInteger|ObjectSetInteger|ObjectGetDouble|ObjectSetDouble|ObjectGetString|ObjectSetString|ObjectMove|EventSetTimer|EventKillTimer|EventSetMillisecondTimer|GetTickCount|GetTickCount64|GetMicrosecondCount|Random|FileOpen|FileClose|FileWrite|FileRead|FileSeek|FileSize|FileIsExist|FileDelete|FileFlush|FileReadString|FileWriteString|FileReadArray|FileWriteArray|FileCopy|FileMove|FileFindFirst|FileFindNext|FileFindClose|FolderCreate|FolderDelete|Print|PrintFormat|DebugBreak|ExpertRemove|SetUserError|Symbols|SeriesInfoInteger|MarketBook|CalendarValue|CalendarEvent|Resource|ChartRedraw|TesterStatistics|IsStopped|UninitializeReason|Digits|SetIndexBuffer|PeriodSeconds|DayOfWeek|Day|Hour|Minute|Month|Year|ObjectCreate|ZeroMemory|OnInit|OnDeinit|OnTick|OnTimer|OnTrade|OnTradeTransaction|OnChartEvent|OnTester|OnBookEvent|OnCalculate|OnStart|OnInit|ChartGetInteger|ChartSetInteger|ChartGetDouble|ChartSetDouble|ChartGetString|ChartSetString|ArrayPrint|CharToStr|TimeDaylightSavings|TimeGMTOffset|TimeTradeServer)'
)
CONST_RE = re.compile(r'^[A-Z][A-Z0-9_]*$')   # ALLCAPS = MQL constants/enums (checked below against #define/enum)
METHOD_PREV = {'.', '>', ':'}
member_ids = set()
for idx, (k, t, ln) in enumerate(toks):
    if k == 'id' and idx > 0 and toks[idx-1][1] in ('.',): member_ids.add((idx))
# locals: gather names declared after a type token anywhere (function scope approximated globally), plus params
unknown = {}
for idx, (k, t, ln) in enumerate(toks):
    if k != 'id' or t in KW or t in alltypes: continue
    if idx in member_ids: continue
    if idx > 0 and toks[idx-1][1] == ':' and idx > 1 and toks[idx-2][1] == ':': continue
    if idx + 1 < n_t and toks[idx+1][1] == ':' and idx + 2 < n_t and toks[idx+2][1] == ':': continue
    o = owner(idx)
    if t in glob_decl or (o is not None and t in loc_decl.get(o, ())): continue
    if BUILTIN_RE.match(t) or CONST_RE.match(t) or t.startswith('MQL') or t.startswith('ENUM_') or t.startswith('SYMBOL_') or t.startswith('ACCOUNT_'): 
        if CONST_RE.match(t) and t not in declared:
            unknown.setdefault(t, []).append(ln)   # report ALLCAPS for manual review (could be MQL const)
        continue
    unknown.setdefault(t, []).append(ln)

# ---- user function call arity ----
def split_args(a, b):
    """tokens strictly between a and b (exclusive) -> list of arg token lists split at depth-0 commas"""
    out = [[]]; d = 0
    for x in toks[a+1:b]:
        if x[0] == 'op' and x[1] in '([{': d += 1
        elif x[0] == 'op' and x[1] in ')]}': d -= 1
        if x[0] == 'op' and x[1] == ',' and d == 0: out.append([]); continue
        out[-1].append(x)
    return out if any(out) else []
def match_paren(a):
    d = 0
    for j in range(a, n_t):
        if toks[j][0] == 'op' and toks[j][1] == '(': d += 1
        elif toks[j][0] == 'op' and toks[j][1] == ')':
            d -= 1
            if d == 0: return j
    return None
defs_sig = {}
for idx, (k, t, ln) in enumerate(toks):
    if k == 'id' and t in funcs and idx > 0 and idx + 1 < n_t and toks[idx+1][1] == '(':
        pv = toks[idx-1]
        if pv[1] in ('*','&') or (pv[0] == 'id' and is_type(pv[1])):
            e = match_paren(idx + 1)
            if e and toks[e+1][1] == '{':
                ps = split_args(idx + 1, e)
                nreq = sum(1 for a in ps if not any(x[1] == '=' for x in a))
                defs_sig.setdefault(t, []).append((nreq, len(ps), ln))
arity_errs = 0
for idx, (k, t, ln) in enumerate(toks):
    if k == 'id' and t in defs_sig and idx + 1 < n_t and toks[idx+1][1] == '(':
        pv = toks[idx-1]
        if pv[1] in ('*','&') or (pv[0] == 'id' and is_type(pv[1])) or (pv[1] in ('.',)): continue
        e = match_paren(idx + 1)
        na = len(split_args(idx + 1, e))
        if not any(lo <= na <= hi for lo, hi, _ in defs_sig[t]):
            print('ERROR line %d: call %s with %d args, definition takes %s' % (ln, t, na, defs_sig[t])); arity_errs += 1
hard_extra = arity_errs
# ---- report ----
for ln, m in sorted(errs): print('ERROR line %d: %s' % (ln, m))
hard = len(errs) + hard_extra
if '--list-unknown' in sys.argv or unknown:
    caps = {k: v for k, v in unknown.items() if CONST_RE.match(k)}
    other = {k: v for k, v in unknown.items() if not CONST_RE.match(k)}
    for k, v in sorted(other.items()):
        print('UNDECLARED? %s (first line %d, %d uses)' % (k, v[0], len(v)))
        hard += 1
    if '--list-unknown' in sys.argv: print('ALLCAPS-not-defined-in-file (MQL5 constants, review list): ' + ' '.join(sorted(caps)))
print('tokens=%d inputs=%d funcs=%d errors=%d' % (len(toks), len(inputs), len(funcs), hard))
sys.exit(1 if hard else 0)
