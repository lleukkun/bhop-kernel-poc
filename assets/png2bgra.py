#!/usr/bin/env python3
"""png2bgra.py IN.png OUT: an 8-bit RGB or RGBA PNG (not interlaced) as the
kernel's splash takes a picture: its width and height (u32 each, little
endian), then a u32 0x00RRGGBB a pixel, row by row, alpha blended over
black. The standard library only: zlib and the PNG filters by hand."""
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


def main(src, dst):
    w, h, rgba = decode(src)
    out = bytearray(struct.pack('<II', w, h))
    for i in range(0, len(rgba), 4):
        r, g, bl, al = rgba[i:i + 4]
        out += struct.pack('<I', (r * al // 255) << 16 | (g * al // 255) << 8 | (bl * al // 255))
    open(dst, 'wb').write(out)


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
