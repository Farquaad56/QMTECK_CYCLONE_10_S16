# FPGA_S16 : Sega System 16A / 16B sur QMTECH Cyclone 10 Starter Kit V3

Projet Quartus Prime **Lite 25.1** pour la carte QMTECH Cyclone 10 Starter Kit V3
(FPGA 10CL080YU484C8G, horloge 50 MHz, SDRAM W9825G6KH 32 Mo). But : faire tourner les jeux
d'arcade Sega **System 16A et 16B**, image et son en HDMI, jeux chargés depuis la carte microSD
par le même menu que les projets [SNES](https://github.com/Farquaad56/QMTECK_CYCLONE_10_SNES) et NES.

- **Cœur prévu** : `jotego/jtcores` (cœurs `s16` et `s16b`, GPL v3), copié sans modification,
  avec l'adaptation à la carte autour.
- **Repris du projet SNES** : menu PicoRV32 + carte SD + OSD, HDMI (hdl-util/hdmi),
  manettes PS2, afficheur 7 segments, simulation Verilator.

État : **étape 2 (simulation) terminée, en attente de validation**. Étape 1 validée : deux images FPGA, une pour le
16A et une pour le 16B (~36 000 LE sur 81 000, ~245 blocs M9K sur 305 chacune).
En simulation Verilator, **Shinobi (16A) et Altered Beast (16B) atteignent l'écran titre puis la démo**.
**Rien n'a encore été essayé sur la carte.** Détails : [doc/PLAN.md](doc/PLAN.md).

## Simulation (WSL Ubuntu-24.04, Verilator 5.020)

```sh
bash tools/gen_jtframe.sh                 # wrappers JTFRAME → rtl/gen/ (déjà dans le dépôt)
bash tools/make_mra.sh mame.xml           # .mra → tools/mra/, .rom → roms/rom/
bash sim/build.sh s16                     # ou s16b
cd sim/run_s16
../obj_s16/Vsim_s16 ../../roms/rom/shinobi.rom --dip fcff --frames 600 --ppm-every 50
python3 ../ppm2png.py out/*.ppm
```

Options : `--frames N`, `--ppm N`, `--ppm-every N`, `--dip HEX`, `--wav fichier`,
`--press bouton@début-fin` (right, left, down, up, b1…b4, start, coin, start2, coin2).
`S16_DIAG=1` affiche les diagnostics (SDRAM, cycles du 68000).

ROM : **non fournies** (le dossier `roms/` est ignoré par git).
