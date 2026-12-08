#!/bin/bash
# Génère, avec l'outil jtframe de jotego, les fichiers que JTFRAME ne met pas dans git :
#   jts16*_game_sdram.v, mem_ports.inc, filtre FIR, macros et listes de fichiers.
# Le résultat va dans rtl/gen/<cœur>/ ; core/ n'est pas touché (travail dans une copie).
# Prérequis (WSL) : outil jtframe compilé depuis core/modules/jtframe/src/jtframe
#   cd core/modules/jtframe/src/jtframe && GOTOOLCHAIN=auto go build -o ~/bin/jtframe .
set -e
REPO=$(cd "$(dirname "$0")/.." && pwd)
JT=${JTFRAME_BIN:-$HOME/bin/jtframe}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

cp -r "$REPO/core/." "$WORK/"
( cd "$WORK" && git init -q && git add -A && git -c user.name=gen -c user.email=gen@local commit -qm gen )

export JTROOT=$WORK JTFRAME=$WORK/modules/jtframe CORES=$WORK/cores MODULES=$WORK/modules
export JTBIN=$WORK/release ROM=$WORK/rom RLS=$WORK/release MRA=$WORK/release/mra

for c in s16 s16b; do
    OUT=$REPO/rtl/gen/$c
    rm -rf "$OUT"; mkdir -p "$OUT"
    cd "$WORK"
    "$JT" mem   $c --target mist
    "$JT" files sim $c --target mist
    cp "$WORK/cores/$c/mist/"* "$OUT/"
    # liste de fichiers, chemins rendus relatifs à la racine du dépôt
    sed -e "s|$WORK/cores/$c/mist/|rtl/gen/$c/|" -e "s|$WORK|core|" game.f > "$OUT/files_sim.f"
    sed "s|$WORK|core|" jtsim_vhdl.f > "$OUT/files_vhdl.f"
    for f in jt8051.vh jt8051_param.vh jt8051.uc; do [ -e $f ] && cp $f "$OUT/"; done
    "$JT" cfgstr $c --target mist --output quartus > "$OUT/macros_quartus.tcl"
    # macros pour Verilator, sans les valeurs qui changent à chaque génération
    "$JT" cfgstr $c --target mist --output verilator \
        | grep -v -E 'JTFRAME_(COMMIT|COMMIT_DEC|TIMESTAMP)=|DATE=' > "$OUT/macros_verilator.f"
    grep -v -E 'JTFRAME_(COMMIT|COMMIT_DEC|TIMESTAMP)=|"DATE=' "$OUT/macros_quartus.tcl" > "$OUT/m.tmp" \
        && mv "$OUT/m.tmp" "$OUT/macros_quartus.tcl"
    rm -f game.f jtsim_vhdl.f jt8051.vh jt8051_param.vh jt8051.uc
    echo "== $c -> rtl/gen/$c"; ls "$OUT"
done
