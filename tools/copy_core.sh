#!/bin/bash
# Copie SANS MODIFICATION les parties utiles de jotego/jtcores dans core/.
# Usage (WSL) : tools/copy_core.sh /chemin/vers/jtcores
# Le dépôt source doit être au commit noté dans core/PROVENANCE.txt, sous-modules
# fx68k, jt51, jt7759 et jt8255 initialisés.
set -e
SRC=${1:-/mnt/h/__FPGA_Emulator__/_sources/jtcores}
DST=$(cd "$(dirname "$0")/.." && pwd)/core

[ -d "$SRC/cores/s16" ] || { echo "jtcores introuvable : $SRC"; exit 1; }
echo "Source : $SRC ($(git -C "$SRC" rev-parse HEAD))"

rm -rf "$DST/cores" "$DST/modules" "$DST/LICENSE"
mkdir -p "$DST/cores" "$DST/modules/jtframe/target"
cp "$SRC/LICENSE" "$DST/"

for c in s16 s16b; do
    mkdir -p "$DST/cores/$c"
    for d in cfg hdl syn firmware cheat README.md; do
        [ -e "$SRC/cores/$c/$d" ] && cp -r "$SRC/cores/$c/$d" "$DST/cores/$c/"
    done
done

J=modules/jtframe
# bin/font0.hex : police lue par $readmem (jtframe_credits, jtframe_font)
mkdir -p "$DST/$J/bin"
cp "$SRC/$J/bin/font0.hex" "$DST/$J/bin/"
for d in LICENSE README.md cfg hdl src syn verilator; do
    cp -r "$SRC/$J/$d" "$DST/$J/"
done
cp -r "$SRC/$J/target/mist" "$DST/$J/target/"
# la cible MiST reprend yc_out.sv de la cible MiSTer
mkdir -p "$DST/$J/target/mister/hdl/sys"
cp -r "$SRC/$J/target/mister/cfg" "$DST/$J/target/mister/"
cp "$SRC/$J/target/mister/hdl/sys/yc_out.sv" "$DST/$J/target/mister/hdl/sys/"

for m in fx68k jt51 jt7759 jt8255 jt8051; do
    mkdir -p "$DST/modules/$m"
    for d in LICENSE README.md cfg hdl syn ucode; do
        [ -e "$SRC/modules/$m/$d" ] && cp -r "$SRC/modules/$m/$d" "$DST/modules/$m/"
    done
done
echo "Copié dans $DST"
