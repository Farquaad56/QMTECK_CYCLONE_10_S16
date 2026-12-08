# FPGA_S16: rules for the assistant

- Language: talk to the user in **French**; README and commit messages in French.
- Board: QMTECH Cyclone 10 Starter Kit V3, 10CL080YU484C8G (81k LEs, 305 M9K), 50 MHz, SDRAM W9825G6KH 32 MB 16-bit, HDMI, microSD over SPI, PS2 pads on J11.
- System: Sega System 16A / 16B (arcade), core jotego/jtcores/cores/s16, image 320x224, NTSC.
- The core in `core/` is **copied unmodified**. Adaptation lives in `rtl/` (`s16_top.sv` board, `s16_system.sv` shared by FPGA and simulation).
- Reference model: https://github.com/Farquaad56/QMTECK_CYCLONE_10_SNES.
- Tool: Quartus Prime Lite 25.1, compiled by the user on their PC (local copy `H:\__FPGA_Emulator__\FPGA_S16`). Ask for the reports, never assume a result.
- Video: frame buffer in M9K (RGB 5-5-5, as in FPGA_SNES) and a free-running HDMI 640x480 @ 60 Hz output, image centred and scaled by an integer factor. Check that the native width times the scale factor fits in 640; if it does not (e.g. 384 px wide), say so and propose 720p or the line doubler.
- Simulation: `sim/` (Verilator). Test in simulation before proposing a build.
- Target games (MAME 0.287 sets in `X:\Mame_0287\roms`): shinobi altbeast goldnaxe fantzone fantzn2x eswat wb3 tetris aliensyn sdi defense passsht dunkshot bayroute aurail cotton ddux exctleag hwchamp mvp quartet riotcity sjryuko sonicbom timescan tturf wrestwar alexkidd afighter aceattac bloxeed bullet fpoint.
- Never commit ROMs (`roms/` is ignored).
- Known pitfalls: Verilator 5.020 re-initialises an initialised variable declared inside an always block; DRAM_DQ[11..15] at 2.5 V is intentional; SDC clk_sys/clk_mem relaxed as in MiSTer.
- Keep README.md (real status) and doc/PLAN.md (ticked milestones) up to date.
