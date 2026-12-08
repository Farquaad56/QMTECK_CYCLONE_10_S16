# FPGA_S16 project plan

## Milestones

1. **Feasibility**: LE / M9K / SDRAM / clock budget of the jotego/jtcores/cores/s16 core. *(to do)*
2. **Game in simulation**: `rtl/s16_system.sv`, .rom loader, Verilator testbench, title screen. *(to do)*
3. **Board integration**: PLLs, HDMI, audio, PS2 pads, menu (folder `ARCADE`), Quartus build, test. *(to do)*
4. **Hardening**: several games, .jic flash. *(to do)*

## Reference core

`jotego/jtcores/cores/s16`, commit `to pin`, licence to check.

| Item | On MiSTer | Size | Here |
|---|---|---|---|
| ROM | | | SDRAM |
| Main RAM | | | |
| VRAM / video RAM | | | M9K? |
| Sound RAM | | | |
| Save RAM | | | |
| Clocks | | | PLL from 50 MHz |

## M9K budget (305 blocks)

| Use | Blocks |
|---|---|
| Menu (PicoRV32 32 KB RAM + OSD text) | ~34 |
| Image 320x224 in RGB 5-5-5 | to compute |
| Core memories | to list |
| HDMI, FIFOs, misc | ~10 to 20 |
| **Total** | **<= 305** |

## Logic (LEs)

To be measured at the first Quartus build (reference: FPGA_SNES = 30 %).

## Video

frame buffer in M9K (RGB 5-5-5, as in FPGA_SNES) and a free-running HDMI 640x480 @ 60 Hz output, image centred and scaled by an integer factor. Check that the native width times the scale factor fits in 640; if it does not (e.g. 384 px wide), say so and propose 720p or the line doubler.
