#!/bin/bash
# Fabrique les .mra (et les .rom) des cœurs s16 et s16b avec l'outil jtframe de jotego,
# à partir de la description des jeux de MAME 0.287 (mame -listxml) : les CRC des .mra
# correspondent donc à nos zip MAME 0.287.
# Usage (WSL) : tools/make_mra.sh <mame.xml> [dossier des zip]
#   .mra -> tools/mra/<cœur>/      .rom -> roms/<cœur>/ (ignoré par git)
set -e
REPO=$(cd "$(dirname "$0")/.." && pwd)
XML=${1:?chemin de mame.xml (mame -listxml)}
ZIP=${2:-/mnt/x/Mame_0287/roms}
JT=${JTFRAME_BIN:-$HOME/bin/jtframe}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

cp -r "$REPO/core/." "$WORK/"
mkdir -p "$WORK/doc"
cp "$XML" "$WORK/doc/mame.xml"
# MAME 0.287 a renommé la région des tuiles du System 16B (gfx1 -> tiles) ;
# on adapte la copie de travail de mame2mra.toml (core/ reste intact).
sed -i 's/"gfx1"/"tiles"/g' "$WORK/cores/s16b/cfg/mame2mra.toml"
( cd "$WORK" && git init -q && git add -A cores modules && git -c user.name=gen -c user.email=gen@local commit -qm gen )

export JTROOT=$WORK JTFRAME=$WORK/modules/jtframe CORES=$WORK/cores MODULES=$WORK/modules
export JTBIN=$WORK/release ROM=$WORK/rom RLS=$WORK/release MRA=$WORK/release/mra

cd "$WORK"
"$JT" mra --reduce doc/mame.xml
for c in s16 s16b; do
    echo "== $c"
    "$JT" mra $c --path "$ZIP" --skipPocket 2>&1 | tail -40 || true
done
find "$WORK/release" "$WORK/rom" -maxdepth 3 | head -20
rm -rf "$REPO/tools/mra"; mkdir -p "$REPO/tools/mra" "$REPO/roms/rom"
cp -r "$WORK/release/mra/." "$REPO/tools/mra/"
[ -d "$WORK/rom" ] && cp -r "$WORK/rom/." "$REPO/roms/rom/"
echo "MRA : $(find "$REPO/tools/mra" -name '*.mra' | wc -l)   ROM : $(find "$REPO/roms/rom" -name '*.rom' | wc -l)"
