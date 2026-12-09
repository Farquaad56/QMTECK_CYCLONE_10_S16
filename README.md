# FPGA_S16 : Sega System 16A / 16B sur QMTECH Cyclone 10 Starter Kit V3

Projet Quartus Prime **Lite 25.1** pour la carte QMTECH Cyclone 10 Starter Kit V3
(FPGA 10CL080YU484C8G, horloge 50 MHz, SDRAM W9825G6KH 32 Mo). But : faire tourner les jeux
d'arcade Sega **System 16A et 16B**, image et son en HDMI, jeux chargés depuis la carte microSD
par le même menu que les projets [SNES](https://github.com/Farquaad56/QMTECK_CYCLONE_10_SNES) et NES.

- **Cœur prévu** : `jotego/jtcores` (cœurs `s16` et `s16b`, GPL v3), copié sans modification,
  avec l'adaptation à la carte autour.
- **Repris du projet SNES** : menu PicoRV32 + carte SD + OSD, HDMI (hdl-util/hdmi),
  manettes PS2, afficheur 7 segments, simulation Verilator.

État : **étape 3 (intégration sur la carte) écrite, en attente des rapports de compilation Quartus**.
Étapes 1 et 2 validées : deux images FPGA, une pour le 16A et une pour le 16B (~36 000 LE sur
81 000, ~245 blocs M9K sur 305 estimés chacune) ; en simulation Verilator, **Shinobi (16A) et
Altered Beast (16B) atteignent l'écran titre puis la démo**, y compris chargés depuis une carte SD
simulée par le menu. **Rien n'a encore été compilé par Quartus ni essayé sur la carte.**
Détails : [doc/PLAN.md](doc/PLAN.md).

## Compilation (Quartus Prime Lite 25.1)

1. Ouvrir `FPGA_S16.qpf`. Deux révisions (menu *Project > Revisions*) : **FPGA_S16A** pour les
   jeux System 16A, **FPGA_S16B** pour les jeux System 16B.
2. *Processing > Start Compilation* pour chaque révision. Le script `tools/quartus_pre.tcl` copie
   d'abord à la racine les fichiers lus par `$readmem` (microcode du 68000 et du 8051).
3. Résultat : `output_files/FPGA_S16A.sof` et `output_files/FPGA_S16B.sof`, à charger par
   *Tools > Programmer* (JTAG).

Les `.qsf` sont produits par `python tools/make_qsf.py` (à relancer si `rtl/gen/` change).
Le firmware du menu est déjà compilé (`firmware/fw*.hex`) ; pour le refaire :
`python -m pip install --user ziglang` puis `python firmware/build.py`.

## Carte SD et commandes

- Fabriquer les jeux : `.\tools\make_roms.ps1` (reprend les `.rom` de `roms\rom` faits par
  `tools/make_mra.sh`), ou `.\tools\make_roms.ps1 -Mra <chemin de mra.exe>` pour les refaire
  avec [mra-tools-c](https://github.com/sebdel/mra-tools-c). Chaque jeu donne `<jeu>.rom` et
  `<jeu>.dsw` dans `roms\FP16` (les 113 jeux des `.mra`, 16A et 16B mélangés) : copier les deux dans le dossier **FP16** de la carte
  (FAT16 ou FAT32). `FP16/boot.rom` (avec `boot.dsw`) se charge tout seul au démarrage.
- Le menu refuse un jeu 16B sur l'image 16A et inversement (ligne `core=` du `.dsw`).
- Menu : haut/bas = choisir, croix ou START = charger, rond = dossier parent, **L2 ou R2** =
  ouvrir / fermer le menu (le jeu est en pause et muet pendant ce temps), **SELECT** = options
  vidéo (scanlines, masque, couleur, mires), **triangle** = DIP du jeu (avec « Redémarrer le jeu »).
  KEY1 : appui court = suivant, appui long = charger.
- En jeu : croix de direction, CARRÉ = bouton 1, CROIX = bouton 2, ROND = bouton 3,
  TRIANGLE = bouton 4, START = départ, SELECT = pièce ; manette 2 = joueur 2 ; KEY1 = départ
  joueur 1 ; bouton RESET (P4) = remise à zéro du jeu.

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

Chemin complet carte SD → menu PicoRV32 → jeu (comme sur la carte) :

```sh
python3 sim/make_sd_image.py roms/rom/shinobi.rom roms/rom/shinobi.dsw -o sim/out/sd_shinobi.img
bash sim/build.sh s16 menu
cd sim/run_s16_menu
../obj_s16_menu/Vsim_s16 --menu +img=../out/sd_shinobi.img --frames 130 --ppm 120
```

`bash sim/lint_top.sh s16` (ou `s16b`) vérifie `rtl/s16_top.sv` avec Verilator.

ROM : **non fournies** (le dossier `roms/` est ignoré par git).
