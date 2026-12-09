#!/bin/bash
# Vérifie s16_top (lint Verilator, sans simulation) : sim/lint_top.sh [s16|s16b]
set -e
CORE=${1:-s16}
cd "$(dirname "$0")/.."
GEN=rtl/gen/$CORE
OBJ=sim/obj_lint_$CORE
mkdir -p "$OBJ"
DEF=""; [ "$CORE" = s16b ] && DEF="+define+S16B"
grep -v -E '/target/mist/|/target/mister/|/hdl/ver/' "$GEN/files_sim.f" > "$OBJ/files.f"
cat >> "$OBJ/files.f" <<EOT
core/modules/jtframe/hdl/cpu/t48/t48_core.v
core/modules/jtframe/hdl/cpu/t80/T80s.v
core/modules/jtframe/hdl/cpu/t8243/t8243_sync_notri.v
rtl/s16_system.sv
rtl/pll_s16.v
rtl/pll_hdmi.v
rtl/ps2_pad.sv
rtl/seg7_diag.sv
rtl/mire_gen.sv
rtl/s16_video.sv
rtl/menu/picorv32.v
rtl/menu/sd_spi.sv
rtl/menu/osd_text.sv
rtl/menu/menu_system.sv

sim/lint_stubs.sv
rtl/s16_top.sv
EOT
verilator --lint-only -Wno-fatal $(sed -E "s/-Wno-(WIDTH|PINMISSING|PINNOTFOUND|IMPLICIT|WIDTHEXPAND|WIDTHTRUNC) //g" sim/wflags.txt) +1800-2017ext+v +1800-2017ext+sv \
    --top-module s16_top -f "$GEN/macros_verilator.f" $DEF \
    -Icore/modules/jtframe/hdl/inc -I"$GEN" -Icore/modules/jt8051/hdl -Icore/modules/fx68k/hdl \
    -f "$OBJ/files.f" > "$OBJ/lint.log" 2>&1 || true; grep -E '%Error' "$OBJ/lint.log" | head -20; grep -E '%Warning' "$OBJ/lint.log" | grep -E 'rtl/s16|rtl/mire|rtl/menu/menu|rtl/pll_s16' | head -40
echo "lint fini"
