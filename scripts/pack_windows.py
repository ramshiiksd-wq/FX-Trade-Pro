#!/usr/bin/env python3
"""Builds the folder for the PC. Usage: pack_windows.py <core.wasm.gz> <out folder>"""
import base64, json, pathlib, shutil, sys
R = pathlib.Path(__file__).resolve().parents[1]; W = R / 'windows'; O = pathlib.Path(sys.argv[2]); (O / 'ChartWeb').mkdir(parents=True, exist_ok=True)
for f in ['index.html', 'page.js', 'icons.js', 'seed.js', 'Start FX Trade.bat', 'README.txt']: shutil.copy(W / f, O / f)
b = base64.b64encode(pathlib.Path(sys.argv[1]).read_bytes()).decode(); k = len(b) // 2      # two files: each stays under 25 MB
(O / 'core1.js').write_text('window.FX_CORE_GZ="' + b[:k] + '";\n'); (O / 'core2.js').write_text('window.FX_CORE_GZ+="' + b[k:] + '";\n')
(O / 'fxcore_src.js').write_text('window.FXCORE_SRC=' + json.dumps((W / 'fxcore.js').read_text()) + ';\n')
for f in (R / 'ChartWeb').iterdir(): shutil.copy(f, O / 'ChartWeb' / f.name)
h = (R / 'ChartWeb/analyze-chart.html').read_text()
hook = "<script>window.webkit={messageHandlers:{ac:{postMessage:m=>parent.postMessage({fxmsg:m},'*')}}};addEventListener('message',e=>{if(e.source===parent&&e.data&&e.data.fxjs)(0,eval)(e.data.fxjs)});</script>\n"
assert '<style>' in h; (O / 'ChartWeb/analyze-chart.html').write_text(h.replace('<style>', hook + '<style>', 1).replace('<a href', '<a target="_blank" rel="noopener" href'))
print('ok', sum(f.stat().st_size for f in O.rglob('*') if f.is_file()) // 1000000, 'MB')
