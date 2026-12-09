#!/usr/bin/env python3
"""Fabrique rtl/menu/font8x8.hex (256 caracteres x 8 lignes) pour le menu.

  0x00-0x7F : font8x8_basic   (ASCII)
  0x80-0x9F : font8x8_block   (U+2580-U+259F : blocs, pour la barre de progression)
  0xA0-0xFF : font8x8_ext_latin (U+00A0-U+00FF : lettres accentuees, Latin-1)
Polices de Daniel Hepper, domaine public (tools/font8x8/README).
Une ligne du .hex = une ligne de 8 pixels, bit 0 = pixel de gauche.
"""
import os
import re

here = os.path.dirname(os.path.abspath(__file__))


def load(name):
    text = open(os.path.join(here, "font8x8", name)).read()
    rows = re.findall(r"\{\s*((?:0x[0-9A-Fa-f]{2}\s*,\s*){7}0x[0-9A-Fa-f]{2})\s*\}", text)
    return [[int(v, 16) for v in r.split(",")] for r in rows]


basic, block, latin = load("font8x8_basic.h"), load("font8x8_block.h"), load("font8x8_ext_latin.h")
assert len(basic) == 128 and len(block) == 32 and len(latin) == 96
glyphs = basic + block + latin
out = os.path.join(here, "..", "..", "rtl", "menu", "font8x8.hex")
with open(out, "w", newline="\n") as f:
    for g in glyphs:
        for row in g:
            f.write(f"{row:02x}\n")
print("ecrit", os.path.normpath(out))
