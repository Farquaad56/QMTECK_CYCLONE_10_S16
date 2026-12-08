# FPGA_S16 : Sega System 16A / 16B sur QMTECH Cyclone 10 Starter Kit V3

Projet Quartus Prime **Lite 25.1** pour la carte QMTECH Cyclone 10 Starter Kit V3
(FPGA 10CL080YU484C8G, horloge 50 MHz, SDRAM W9825G6KH 32 Mo). But : faire tourner les jeux
d'arcade Sega **System 16A et 16B**, image et son en HDMI, jeux chargés depuis la carte microSD
par le même menu que les projets [SNES](https://github.com/Farquaad56/QMTECK_CYCLONE_10_SNES) et NES.

- **Cœur prévu** : `jotego/jtcores` (cœurs `s16` et `s16b`, GPL v3), copié sans modification,
  avec l'adaptation à la carte autour.
- **Repris du projet SNES** : menu PicoRV32 + carte SD + OSD, HDMI (hdl-util/hdmi),
  manettes PS2, afficheur 7 segments, simulation Verilator.

État : **étape 1 (faisabilité) terminée, en attente de validation**. Le cœur tient
largement dans le 10CL080 (~36 000 LE sur 81 000, ~245 blocs M9K sur 305 avec l'image
complète) ; il faut deux images FPGA, une pour le 16A et une pour le 16B.
Rien n'est encore écrit en HDL. Détails : [doc/PLAN.md](doc/PLAN.md).

ROM : **non fournies** (le dossier `roms/` est ignoré par git).
