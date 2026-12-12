#!/usr/bin/env python3
"""Builds a compilable stub engine class from XAUGoldProApp.swift: the three classic signal functions VERBATIM plus the
static math they call, with Date() routed to a test clock. Used twice: the old inline code (git cb0fdd0) and the new
wrappers (HEAD), so tests/classic/equiv_main.swift can prove both produce identical state.
Usage: extract_engine.py <XAUGoldProApp.swift> <ClassName> <out.swift>"""
import sys, re
src, cls, out = sys.argv[1], sys.argv[2], sys.argv[3]
lines = open(src, encoding='utf-8').read().split('\n')

def block(pat, after=420):
    for i, l in enumerate(lines):
        if i > after and l.startswith(pat):
            ind = len(l) - len(l.lstrip()); j = i
            if l.rstrip().endswith('}') and l.count('{') == l.count('}'):
                return lines[i:i + 1]
            j = i + 1
            while not (lines[j].startswith(' ' * ind + '}') and len(lines[j]) - len(lines[j].lstrip()) == ind): j += 1
            return lines[i:j + 1]
    raise SystemExit('not found: ' + pat)

funcs = ['    func evaluateNormalSignals(livePrice: Double) {',
         '    func evaluateBounceSignals(livePrice: Double, silent: Bool = false) {',
         '    func evaluateScalpSignals(livePrice: Double) {',
         '    func isFreshBar(_ barOpen: TimeInterval, barSeconds: Double) -> Bool {',
         '    static func ema(_ data: [Double], period: Int) -> Double {',
         '    static func emaSeries(_ data: [Double], period: Int) -> [Double] {',
         '    static func rsi(_ data: [Double], period: Int) -> Double {',
         '    static func atr(_ bars: [GoldCandle], period: Int) -> Double {',
         '    static func adxFull(_ bars: [GoldCandle], period: Int)',
         '    static func keyLevels(_ bars: [GoldCandle], tolerance: Double) -> [Double] {',
         '    static func smcVote(_ bars: [GoldCandle], atr: Double) -> (vote: String, label: String) {',
         '    static func vwap(_ bars: ArraySlice<GoldCandle>) -> Double {',
         '    static func consensusVotesNeeded(_ active: Int, pct: Int) -> Int {',
         '    static func dubaiKillzoneStatus() -> (String, Bool) {']
body = []
for f in funcs:
    body += block(f) + ['']
text = '\n'.join(body).replace('Date()', 'TestClock.date')
stub = open(__file__.replace('extract_engine.py', 'stub_members.swift.txt'), encoding='utf-8').read()
open(out, 'w', encoding='utf-8').write('import Foundation\n\nfinal class %s {\n%s\n%s\n}\n' % (cls, stub, text))
print(cls, 'lines', text.count('\n'))
