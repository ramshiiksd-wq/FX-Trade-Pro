#!/usr/bin/env python3
"""Fail if fx-snap/market.png is not a navy canvas (black/grey means the theme didn't paint)."""
from pathlib import Path
import struct, zlib, sys

path = Path(sys.argv[1] if len(sys.argv) > 1 else "fx-snap/market.png")
if not path.exists():
    print("snapshot missing", path, file=sys.stderr)
    sys.exit(1)

def pixels_from_pil(p):
    from PIL import Image
    im = Image.open(p).convert("RGB")
    w, h = im.size
    pix = im.load()
    def get(x, y, pix=pix):
        return pix[x, y]
    return w, h, get

def pixels_from_stdlib(p):
    data = p.read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
    pos = 8
    width = height = bit_depth = color_type = None
    idat = b""
    while pos < len(data):
        ln = struct.unpack(">I", data[pos:pos+4])[0]
        typ = data[pos+4:pos+8]
        chunk = data[pos+8:pos+8+ln]
        pos += 12 + ln
        if typ == b"IHDR":
            width, height, bit_depth, color_type = struct.unpack(">IIBB", chunk[:10])
        elif typ == b"IDAT":
            idat += chunk
        elif typ == b"IEND":
            break
    raw = zlib.decompress(idat)
    if bit_depth != 8 or color_type not in (2, 6):
        raise SystemExit(f"unsupported png type {color_type}/{bit_depth}")
    bpp = 3 if color_type == 2 else 4
    stride = width * bpp
    rows = []
    i = 0
    prev = bytearray(stride)
    for y in range(height):
        filt = raw[i]; i += 1
        row = bytearray(raw[i:i+stride]); i += stride
        if filt == 1:
            for x in range(stride):
                row[x] = (row[x] + (row[x-bpp] if x >= bpp else 0)) & 255
        elif filt == 2:
            for x in range(stride):
                row[x] = (row[x] + prev[x]) & 255
        elif filt == 3:
            for x in range(stride):
                left = row[x-bpp] if x >= bpp else 0
                row[x] = (row[x] + ((left + prev[x]) // 2)) & 255
        elif filt == 4:
            def paeth(a, b, c):
                p = a + b - c
                pa, pb, pc = abs(p-a), abs(p-b), abs(p-c)
                return a if pa <= pb and pa <= pc else (b if pb <= pc else c)
            for x in range(stride):
                a = row[x-bpp] if x >= bpp else 0
                c = prev[x-bpp] if x >= bpp else 0
                row[x] = (row[x] + paeth(a, prev[x], c)) & 255
        elif filt != 0:
            raise SystemExit(f"unsupported filter {filt}")
        rows.append(bytes(row)); prev = row
    def get(x, y, rows=rows, bpp=bpp):
        o = x * bpp
        r = rows[y]
        return r[o], r[o+1], r[o+2]
    return width, height, get

try:
    w, h, get = pixels_from_pil(path)
except Exception:
    w, h, get = pixels_from_stdlib(path)

print(f"snapshot {w}x{h}")
# iPhone 17 Pro Max logical 440 x 956 pt at 3x is 1320 x 2868.
if (w, h) != (1320, 2868):
    print(f"FAIL snapshot is not iPhone 17 Pro Max 3x (expected 1320x2868, got {w}x{h})")
    sys.exit(1)


def avg(x0, y0, x1, y1):
    n = rs = gs = bs = 0
    for y in range(y0, y1):
        for x in range(x0, x1):
            r, g, b = get(x, y)
            rs += r; gs += g; bs += b; n += 1
    return rs/n, gs/n, bs/n

samples = {
    "title-gutter": avg(20, int(h * 0.07), 50, int(h * 0.16)),
    "mid-gutter":   avg(20, int(h * 0.45), 50, int(h * 0.50)),
}
for name, (r, g, b) in samples.items():
    print(f"{name} rgb=({r:.1f}, {g:.1f}, {b:.1f})")

def is_navy(r, g, b):
    # Navy: blue dominates, not a black or grey fill. Mid-screen is darker (~#070f25).
    return b >= 28 and (b - r) >= 16 and b > g and r < 50

ok = True
for name, trip in samples.items():
    if not is_navy(*trip):
        print(f"FAIL {name} is not navy: rgb=({trip[0]:.1f}, {trip[1]:.1f}, {trip[2]:.1f})")
        ok = False
if not ok:
    sys.exit(1)
print("navy background OK")
status = path.parent / "status.txt"
status.parent.mkdir(parents=True, exist_ok=True)
status.write_text("navy-ok\n")
