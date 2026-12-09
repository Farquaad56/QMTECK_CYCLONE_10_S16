#!/usr/bin/env python3
"""Tables de couleur des effets d'écran (rtl/snes_video.sv) : rtl/crt_lut_{r,g,b}.hex.

Comme le GUI de PuceArcade JammaGui (postfx.rs gamma_lut puis crt_light.rs finish) :
sortie = min(255, noir + gamma(v) x gain de température x (1 - noir / 255)).
Adresse = mode x 256 + valeur ; modes : 0 neutre, 1 gamma 1,10 (Sony Trinitron),
2 moniteur d'arcade 15 kHz (gamma 1,10, 9 300 K, noir 2 %), 3 = 2.
    python tools/make_crt_lut.py
"""
import math
import os


def kelvin_rgb(k):
    t = k / 100
    r = 255 if t <= 66 else 329.7 * (t - 60) ** -0.1332
    g = 99.47 * math.log(t) - 161.12 if t <= 66 else 288.12 * (t - 60) ** -0.0755
    b = 255 if t >= 66 else (0 if t <= 19 else 138.52 * math.log(t - 10) - 305.04)
    return [min(max(c, 0), 255) / 255 for c in (r, g, b)]


def temp_gains(hundreds):
    if hundreds == 65:
        return [1.0, 1.0, 1.0]
    a, n = kelvin_rgb(hundreds * 100), kelvin_rgb(6500)
    g = [a[i] / max(n[i], 1e-3) for i in range(3)]
    m = max(max(g), 1e-3)
    return [v / m for v in g]


MODES = [(100, 65, 0), (110, 65, 0), (110, 93, 2), (110, 93, 2)]   # gamma %, température, noir %
here = os.path.dirname(os.path.abspath(__file__))
out = [[], [], []]
for gamma, temp, black_pct in MODES:
    t = temp_gains(temp)
    black = black_pct / 100 * 255
    lift = 1 - black / 255
    for v in range(256):
        gv = v if gamma == 100 else round(255 * (v / 255) ** (gamma / 100))
        for c in range(3):
            f = gv if (temp == 65 and black_pct == 0) else min(255, int(black + gv * t[c] * lift))
            out[c].append(f)
for c, name in enumerate("rgb"):
    with open(os.path.join(here, "..", "rtl", f"crt_lut_{name}.hex"), "w", newline="\n") as f:
        f.write("".join(f"{v:02x}\n" for v in out[c]))
