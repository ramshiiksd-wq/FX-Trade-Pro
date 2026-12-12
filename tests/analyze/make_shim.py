#!/usr/bin/env python3
"""Builds Shim.swift: a RealtimeGoldEngine class with ONLY the static math AnalyzeStrategies.swift calls (copied VERBATIM from XAUGoldProApp.swift),
so the pure Analyze file compiles and runs on Linux. Usage: make_shim.py <XAUGoldProApp.swift> <out.swift>"""
import sys
src, out = sys.argv[1], sys.argv[2]
lines = open(src, encoding='utf-8').read().split('\n')
def block(pat):
    for i, l in enumerate(lines):
        if l.startswith(pat):
            ind = len(l) - len(l.lstrip())
            code = l.split('//')[0].rstrip()
            if code.endswith('}') and code.count('{') == code.count('}'): return lines[i:i + 1]
            j = i + 1
            while not (lines[j].startswith(' ' * ind + '}') and len(lines[j]) - len(lines[j].lstrip()) == ind): j += 1
            return lines[i:j + 1]
    raise SystemExit('not found: ' + pat)
funcs = ['    static func ema(_ data: [Double], period: Int) -> Double {',
         '    static func emaSeries(_ data: [Double], period: Int) -> [Double] {',
         '    static func rsi(_ data: [Double], period: Int) -> Double {',
         '    static func atr(_ bars: [GoldCandle], period: Int) -> Double {',
         '    static func adxFull(_ bars: [GoldCandle], period: Int)',
         '    static func keyLevels(_ bars: [GoldCandle], tolerance: Double) -> [Double] {',
         '    static func smcVote(_ bars: [GoldCandle], atr: Double) -> (vote: String, label: String) {',
         '    static func vwap(_ bars: ArraySlice<GoldCandle>) -> Double {',
         '    static func consensusVotesNeeded(_ active: Int, pct: Int) -> Int {',
         '    static func goldMarketScheduledClosed(_ date: Date = Date()) -> Bool { GoldMath']
body = []
for f in funcs: body += block(f) + ['']
open(out, 'w', encoding='utf-8').write('import Foundation\n\nfinal class RealtimeGoldEngine {\n%s\n}\n' % '\n'.join(body))
print('shim lines', len(body))
