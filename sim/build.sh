#!/bin/bash
# Compile le banc Verilator : sim/obj_<cœur>/Vsim_s16
#   sim/build.sh [s16|s16b]      (s16 = System 16A, s16b = System 16B ; défaut s16)
# Liste de fichiers : celle produite par l'outil jtframe (rtl/gen/<cœur>/files_sim.f),
# sans la cible MiST ni les modèles de test de JTFRAME, avec les versions Verilog
# des processeurs écrits en VHDL (t48, T80) que JTFRAME fournit pour Verilator.
set -e
CORE=${1:-s16}
cd "$(dirname "$0")/.."
GEN=rtl/gen/$CORE
OBJ=sim/obj_$CORE
mkdir -p "$OBJ"

grep -v -E '/target/mist/|/target/mister/|/hdl/ver/(mt48lc16m16a2|video_dump|spitx|fast_pll)' "$GEN/files_sim.f" > "$OBJ/files.f"
cat >> "$OBJ/files.f" <<EOF
core/modules/jtframe/hdl/cpu/t48/t48_core.v
core/modules/jtframe/hdl/cpu/t80/T80s.v
core/modules/jtframe/hdl/cpu/t8243/t8243_sync_notri.v
rtl/s16_system.sv
sim/sim_s16.sv
EOF

verilator --cc --exe --build -j 0 -O3 --x-assign fast --x-initial fast \
    $(cat sim/wflags.txt) +1800-2017ext+v +1800-2017ext+sv \
    --top-module sim_s16 -o Vsim_s16 --Mdir "$OBJ" \
    -f "$GEN/macros_verilator.f" +define+SIMULATION +define+JTFRAME_SIM_DIPS=32\'hffffffff \
    -Icore/modules/jtframe/hdl/inc -I"$GEN" -Icore/modules/jt8051/hdl -Icore/modules/fx68k/hdl \
    -CFLAGS "-O2 -I$(pwd)/core/modules/jtframe/verilator" \
    -f "$OBJ/files.f" \
    "$(pwd)/sim/sim_main.cpp" "$(pwd)/core/modules/jtframe/verilator/sdram.cpp"

# fichiers lus par $readmem au démarrage (chemins relatifs au dossier d'exécution)
RUN=sim/run_$CORE
mkdir -p "$RUN"
cp core/modules/fx68k/hdl/microrom.mem core/modules/fx68k/hdl/nanorom.mem "$RUN/"
cp "$GEN"/*.hex "$RUN/" 2>/dev/null || true
echo "Banc prêt : $OBJ/Vsim_s16 (lancer depuis $RUN)"
