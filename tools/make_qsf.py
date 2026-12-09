#!/usr/bin/env python3
"""Fabrique FPGA_S16A.qsf et FPGA_S16B.qsf (révisions du projet FPGA_S16.qpf).

    python tools/make_qsf.py

Pour chaque cœur : macros et fichiers produits par l'outil jtframe (rtl/gen/<cœur>,
tools/gen_jtframe.sh), sans les cibles MiST/MiSTer ni les modèles de simulation,
puis les fichiers de rtl/ et le brochage de la carte (tools/pins.qsf.txt, repris de FPGA_SNES).
"""
import os

root = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
OWN = ["rtl/s16_system.sv", "rtl/pll_s16.v", "rtl/pll_hdmi.v", "rtl/ps2_pad.sv",
       "rtl/seg7_diag.sv", "rtl/mire_gen.sv", "rtl/s16_video.sv",
       "rtl/menu/picorv32.v", "rtl/menu/sd_spi.sv", "rtl/menu/osd_text.sv",
       "rtl/menu/menu_system.sv"] + sorted(
    "hdl-util_hdmi/src/" + f for f in os.listdir(os.path.join(root, "hdl-util_hdmi/src")))
OWN.append("rtl/s16_top.sv")


def lines(path):
    with open(os.path.join(root, path), encoding="utf-8") as f:
        return [l.strip() for l in f if l.strip()]


def make(core, rev, extra_macro):
    gen = f"rtl/gen/{core}"
    out = [f"# {rev} : Sega System {'16B' if core == 's16b' else '16A'} (cœur jtcores {core})",
           "# Fichier produit par tools/make_qsf.py : ne pas modifier à la main.",
           "",
           'set_global_assignment -name FAMILY "Cyclone 10 LP"',
           "set_global_assignment -name DEVICE 10CL080YU484C8G",
           "set_global_assignment -name TOP_LEVEL_ENTITY s16_top",
           'set_global_assignment -name LAST_QUARTUS_VERSION "25.1.0 Lite Edition"',
           "set_global_assignment -name PROJECT_OUTPUT_DIRECTORY output_files",
           "set_global_assignment -name MIN_CORE_JUNCTION_TEMP 0",
           "set_global_assignment -name MAX_CORE_JUNCTION_TEMP 85",
           "set_global_assignment -name ERROR_CHECK_FREQUENCY_DIVISOR 1",
           'set_global_assignment -name RESERVE_ALL_UNUSED_PINS_WEAK_PULLUP "AS INPUT TRI-STATED"',
           'set_global_assignment -name CYCLONEII_RESERVE_NCEO_AFTER_CONFIGURATION "USE AS REGULAR IO"',
           'set_global_assignment -name OPTIMIZATION_MODE "HIGH PERFORMANCE EFFORT"',
           "set_global_assignment -name VHDL_INPUT_VERSION VHDL_2008",
           "set_global_assignment -name VERILOG_INPUT_VERSION SYSTEMVERILOG_2005",
           "set_global_assignment -name NUM_PARALLEL_PROCESSORS ALL",
           "set_global_assignment -name SDC_FILE FPGA_S16.sdc",
           'set_global_assignment -name PRE_FLOW_SCRIPT_FILE "quartus_sh:tools/quartus_pre.tcl"',
           f"set_global_assignment -name SEARCH_PATH {gen}",
           "set_global_assignment -name SEARCH_PATH core/modules/jtframe/hdl/inc",
           "set_global_assignment -name SEARCH_PATH core/modules/jt8051/hdl",
           "set_global_assignment -name SEARCH_PATH core/modules/fx68k/hdl",
           "", "# Macros de JTFRAME (rtl/gen, identiques à la simulation)"]
    out += lines(f"{gen}/macros_quartus.tcl")
    if extra_macro:
        out.append(f'set_global_assignment -name VERILOG_MACRO "{extra_macro}"')
    out += ["", "# Cœur jtcores et JTFRAME (core/, non modifié)"]
    for f in lines(f"{gen}/files_sim.f"):
        if "/target/" in f or "/hdl/ver/" in f:
            continue
        kind = "SYSTEMVERILOG_FILE" if f.endswith(".sv") else "VERILOG_FILE"
        out.append(f"set_global_assignment -name {kind} {f}")
    for f in lines(f"{gen}/files_vhdl.f"):
        out.append(f"set_global_assignment -name VHDL_FILE {f}")
    out += ["", "# Adaptation à la carte (rtl/) et HDMI (hdl-util)"]
    for f in OWN:
        kind = "SYSTEMVERILOG_FILE" if f.endswith(".sv") else "VERILOG_FILE"
        out.append(f"set_global_assignment -name {kind} {f}")
    out += ["", "# Brochage QMTECH Cyclone 10 Starter Kit V3 (repris de FPGA_SNES)"]
    out += lines("tools/pins.qsf.txt")
    with open(os.path.join(root, f"{rev}.qsf"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")
    print(f"{rev}.qsf")


make("s16", "FPGA_S16A", None)
make("s16b", "FPGA_S16B", None)   # S16B est déjà dans les macros du cœur
