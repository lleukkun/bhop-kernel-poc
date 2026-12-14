#!/usr/bin/env python3
"""Writes an 8x16 console font (PSF 1 or 2, gzipped or not, with a Unicode
table) as VGA's: 256 glyphs of code page 437, 16 bytes each, a byte a row,
the leftmost pixel the highest bit. For the Raspberry Pi's text console,
which has no VGA card to take its font from: build.sh makes it from the
host's console-setup font (Uni2-VGA16), as the PC's tree takes the host's
programs. A character the font lacks gets '?'.

Usage: tools/psf2vga.py FONT.psf[.gz] OUT
"""
import gzip
import struct
import sys

# Code page 437's first 32 characters and 0x7F, as the VGA font draws them;
# the rest of the low half is ASCII, the high half Python's cp437 codec.
LOW = ("\u0000☺☻♥♦♣♠•◘○◙♂♀♪♫☼►◄↕‼¶§▬↨↑↓→←∟↔▲▼")


def cp437(b):
    if b < 0x20:
        return LOW[b]
    if b == 0x7F:
        return "⌂"
    return bytes([b]).decode("cp437")


def read_psf(data):
    """(glyph height, glyph bytes, glyphs, {code point: glyph index})"""
    if data[:2] == b"\x36\x04":
        mode, height = data[2], data[3]
        count = 512 if mode & 1 else 256
        glyphs = [data[4 + height * i:4 + height * (i + 1)] for i in range(count)]
        table = {}
        if mode & 2:
            at = 4 + height * count
            for i in range(count):
                while True:
                    (cp,) = struct.unpack_from("<H", data, at)
                    at += 2
                    if cp == 0xFFFF:
                        break
                    if cp != 0xFFFE:
                        table.setdefault(cp, i)
        return height, glyphs, table
    if data[:4] == b"\x72\xb5\x4a\x86":
        _, header, flags, count, size, height, width = struct.unpack_from("<7I", data, 4)
        if width > 8:
            raise SystemExit("psf2vga: glyphs wider than 8 pixels")
        glyphs = [data[header + size * i:header + size * (i + 1)] for i in range(count)]
        table = {}
        if flags & 1:
            at = header + size * count
            for i in range(count):
                while data[at] != 0xFF:
                    if data[at] == 0xFE:
                        at += 1
                        continue
                    n = 1 if data[at] < 0x80 else 2 if data[at] < 0xE0 else 3 if data[at] < 0xF0 else 4
                    table.setdefault(ord(data[at:at + n].decode("utf-8")), i)
                    at += n
                at += 1
        return height, glyphs, table
    raise SystemExit("psf2vga: not a PSF font")


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__.strip().splitlines()[-1])
    path, out = sys.argv[1], sys.argv[2]
    with open(path, "rb") as f:
        data = f.read()
    if data[:2] == b"\x1f\x8b":
        data = gzip.decompress(data)
    height, glyphs, table = read_psf(data)
    if height != 16:
        raise SystemExit("psf2vga: %d-pixel glyphs, not 16" % height)
    if not table:
        table = {i: i for i in range(len(glyphs))}
    missing = table.get(ord("?"), 0)
    font = bytearray()
    for b in range(256):
        font += glyphs[table.get(ord(cp437(b)), missing)][:16]
    with open(out, "wb") as f:
        f.write(font)


main()
