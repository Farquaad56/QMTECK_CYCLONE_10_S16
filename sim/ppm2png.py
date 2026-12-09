#!/usr/bin/env python3
"""Convertit les images PPM (P6) du banc de simulation en PNG, sans dépendance.
Usage : python3 sim/ppm2png.py sim/run_s16/out/*.ppm"""
import struct
import sys
import zlib


def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)


def ppm2png(src, dst):
    data = open(src, "rb").read()
    parts = data.split(b"\n", 3)          # P6 / largeur hauteur / 255 / pixels
    w, h = map(int, parts[1].split())
    px = parts[3]
    raw = b"".join(b"\0" + px[y * w * 3:(y + 1) * w * 3] for y in range(h))
    with open(dst, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)))
        f.write(chunk(b"IDAT", zlib.compress(raw, 9)))
        f.write(chunk(b"IEND", b""))


if __name__ == "__main__":
    for name in sys.argv[1:]:
        ppm2png(name, name[:-4] + ".png")
