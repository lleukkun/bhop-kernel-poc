#!/usr/bin/env python3
"""pngscale.py IN.png SIZE OUT.png: a square RGBA PNG made SIZE x SIZE,
each output pixel the area average of what it covers (alpha weighted).
For panel icons; the standard library only."""
import struct
import sys
import zlib

from png2bgra import decode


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
