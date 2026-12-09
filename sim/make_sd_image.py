#!/usr/bin/env python3
"""Image de carte SD (FAT32, sans table de partitions) pour la simulation du menu :
ARCADE/BOOT.ROM (et ARCADE/BOOT.DSW si donné), plus d'autres fichiers .rom/.dsw éventuels.
Écrite en Python pur (pas besoin de dosfstools ni de mtools), noms courts 8.3 seulement.
Adapté de FPGA_SNES (sim/make_sd_image.py, qui passait par mkfs.fat et mtools).

    python3 sim/make_sd_image.py jeu.rom [jeu.dsw] [autre.rom ...] [-o sim/out/sd_s16.img]
"""
import os
import struct
import sys

SECT, SPC, RSVD, NFATS = 512, 1, 32, 2
SIZE_MB = 64


def short_name(name):
    base, ext = os.path.splitext(os.path.basename(name))
    base = base.upper()[:8].ljust(8)
    ext = ext.upper().lstrip(".")[:3].ljust(3)
    return (base + ext).encode("ascii")


def dirent(name11, attr, cluster, size):
    return struct.pack("<11sBBBHHHHHHHI", name11, attr, 0, 0, 0, 0, 0,
                       cluster >> 16, 0, 0, cluster & 0xFFFF, size)


def main():
    args, out = [], os.path.join(os.path.dirname(os.path.abspath(__file__)), "out", "sd_s16.img")
    it = iter(sys.argv[1:])
    for a in it:
        if a == "-o":
            out = next(it)
        else:
            args.append(a)
    if not args:
        sys.exit(__doc__)
    files = []                                           # (nom 8.3, données)
    for i, p in enumerate(args):
        data = open(p, "rb").read()
        if i == 0:
            files.append((b"BOOT    ROM", data))
        elif i == 1 and p.lower().endswith(".dsw"):
            files.append((b"BOOT    DSW", data))
        else:
            files.append((short_name(p), data))

    total = SIZE_MB * 1024 * 1024 // SECT
    # taille d'une FAT : assez d'entrées pour tous les clusters
    fatsz = 1
    while True:
        clusters = (total - RSVD - NFATS * fatsz) // SPC
        if fatsz * SECT // 4 >= clusters + 2:
            break
        fatsz += 1
    data_lba = RSVD + NFATS * fatsz
    cbytes = SPC * SECT

    fat = [0x0FFFFFF8, 0x0FFFFFFF]
    img = {}                                              # cluster -> octets

    def alloc(data):
        n = max(1, (len(data) + cbytes - 1) // cbytes)
        first = len(fat)
        for k in range(n):
            fat.append(first + k + 1 if k < n - 1 else 0x0FFFFFFF)
            img[first + k] = data[k * cbytes:(k + 1) * cbytes]
        return first

    root = alloc(b"")                                     # cluster 2
    arcade = alloc(b"")
    entries = [dirent(b".          ", 0x10, arcade, 0), dirent(b"..         ", 0x10, 0, 0)]
    for name, data in files:
        entries.append(dirent(name, 0x20, alloc(data), len(data)))
    assert len(entries) * 32 <= cbytes, "trop de fichiers pour un dossier d'un cluster"
    img[arcade] = b"".join(entries)
    img[root] = dirent(b"ARCADE     ", 0x10, arcade, 0)

    bs = bytearray(SECT)
    bs[0:3] = b"\xEB\x58\x90"
    bs[3:11] = b"MSWIN4.1"
    struct.pack_into("<HBHBHHBHHHII", bs, 11, SECT, SPC, RSVD, NFATS, 0, 0, 0xF8, 0, 63, 255, 0, total)
    struct.pack_into("<IHHIHH", bs, 36, fatsz, 0, 0, root, 1, 6)
    struct.pack_into("<BBBI11s8s", bs, 64, 0x80, 0, 0x29, 0x12345678, b"S16 SIM    ", b"FAT32   ")
    bs[510:512] = b"\x55\xAA"

    fsinfo = bytearray(SECT)
    struct.pack_into("<I", fsinfo, 0, 0x41615252)
    struct.pack_into("<III", fsinfo, 484, 0x61417272, 0xFFFFFFFF, 0xFFFFFFFF)
    fsinfo[510:512] = b"\x55\xAA"

    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    fat_bytes = struct.pack(f"<{len(fat)}I", *fat)
    with open(out, "wb") as f:
        f.truncate(total * SECT)
        for lba, blk in ((0, bs), (1, fsinfo), (6, bs), (7, fsinfo)):
            f.seek(lba * SECT); f.write(blk)
        for k in range(NFATS):
            f.seek((RSVD + k * fatsz) * SECT); f.write(fat_bytes)
        for c, blk in img.items():
            f.seek((data_lba + (c - 2) * SPC) * SECT); f.write(blk)
    print(f"{out} : {len(files)} fichier(s) dans ARCADE")


if __name__ == "__main__":
    main()
