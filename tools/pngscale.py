#!/usr/bin/env python3
"""pngscale.py IN.png SIZE OUT.png: a square RGBA PNG made SIZE x SIZE,
each output pixel the area average of what it covers (alpha weighted).
For panel icons; the standard library only."""
import struct
import sys
import zlib


def paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    return b if pb <= pc else c


def decode(src):
    """An 8-bit RGB or RGBA PNG: (width, height, RGBA bytes)."""
    data = open(src, 'rb').read()
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        sys.exit(f'{src}: not a PNG')
    at, idat = 8, b''
    while at < len(data):
        n, kind = struct.unpack('>I4s', data[at:at + 8])
        chunk = data[at + 8:at + 8 + n]
        if kind == b'IHDR':
            w, h, depth, colour, _, _, interlace = struct.unpack('>IIBBBBB', chunk)
        elif kind == b'IDAT':
            idat += chunk
        at += 12 + n
    if depth != 8 or colour not in (2, 6) or interlace:
        sys.exit(f'{src}: wants 8-bit RGB or RGBA, not interlaced')
    bpp = 4 if colour == 6 else 3
    raw = zlib.decompress(idat)
    stride = w * bpp
    prev = bytearray(stride)
    rgba = bytearray()
    for y in range(h):
        f = raw[y * (stride + 1)]
        line = bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for i in range(stride):
            a = line[i - bpp] if i >= bpp else 0
            b = prev[i]
            c = prev[i - bpp] if i >= bpp else 0
            line[i] = (line[i] + (0, a, b, (a + b) // 2, paeth(a, b, c))[f]) & 0xFF
        for x in range(w):
            rgba += line[x * bpp:x * bpp + 3] + (line[x * bpp + 3:x * bpp + 4] if bpp == 4 else b'\xff')
        prev = line
    return w, h, rgba


def chunk(kind, data):
    return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))


def main(src, size, dst):
    w, h, rgba = decode(src)
    n = int(size)
    out = bytearray()
    for oy in range(n):
        out.append(0)                                   # filter: none
        y0, y1 = oy * h / n, (oy + 1) * h / n
        for ox in range(n):
            x0, x1 = ox * w / n, (ox + 1) * w / n
            acc = [0.0] * 4
            area = 0.0
            for y in range(int(y0), min(h, int(y1 + 0.999999))):
                fy = min(y + 1, y1) - max(y, y0)
                for x in range(int(x0), min(w, int(x1 + 0.999999))):
                    f = fy * (min(x + 1, x1) - max(x, x0))
                    r, g, b, a = rgba[4 * (y * w + x):4 * (y * w + x) + 4]
                    acc[0] += r * a * f
                    acc[1] += g * a * f
                    acc[2] += b * a * f
                    acc[3] += a * f
                    area += f
            a = acc[3]
            px = [round(c / a) if a else 0 for c in acc[:3]] + [round(a / area)]
            out += bytes(min(255, v) for v in px)
    png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', n, n, 8, 6, 0, 0, 0))
    png += chunk(b'IDAT', zlib.compress(bytes(out), 9)) + chunk(b'IEND', b'')
    open(dst, 'wb').write(png)


if __name__ == '__main__':
    main(*sys.argv[1:])
