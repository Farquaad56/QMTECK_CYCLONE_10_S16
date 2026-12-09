# Plan du projet et étude de faisabilité

## Jalons

1. **Faisabilité** : budget LE / M9K / SDRAM / horloges du cœur `jotego/jtcores/cores/s16`,
   choix d'organisation. *(fait, validé : deux images 16A/16B, Shinobi d'abord, bloxeed et
   hwchamp écartés)*
2. **Jeu en simulation** : enveloppe JTFRAME générée, `rtl/s16_system.sv`, chargeur `.rom`,
   banc Verilator, jusqu'à l'écran titre de Shinobi (16A) puis d'un jeu 16B.
   *(fait en simulation : Shinobi 16A et Altered Beast 16B atteignent l'écran titre puis la démo)*
   - [x] wrappers JTFRAME générés (`tools/gen_jtframe.sh` → `rtl/gen/`)
   - [x] `.mra` (115) et `.rom` (113) générés depuis les zip MAME 0.287 (`tools/make_mra.sh`)
   - [x] banc Verilator (`sim/build.sh`, `sim/sim_main.cpp`), modèle SDRAM de JTFRAME
   - [x] Shinobi (16A) : écran titre et démo
   - [x] un jeu 16B (Altered Beast, set 8, MCU 8751) : écran titre et démo
   - [ ] `tools/make_roms.ps1` (mra-tools-c) essayé sur le PC
3. **Intégration sur la carte** : PLL, HDMI, son, manettes PS2, menu (dossier `ARCADE`),
   compilation Quartus, essai. *(validé pour démarrer ; écrit, en attente des rapports Quartus)*
   - [x] `rtl/s16_top.sv` : PLL clk48/clk24, horloge SDRAM par DDIO, manettes, menu, son, 7 segments
   - [x] `rtl/s16_video.sv` : tampon 320x224 en M9K, HDMI 640x480 (x2), effets et mires de FPGA_SNES
   - [x] menu : dossier `ARCADE`, `boot.rom`, page des DIP (fichiers `.dsw`), contrôle 16A/16B
   - [x] projet Quartus `FPGA_S16.qpf` (révisions `FPGA_S16A`, `FPGA_S16B`) et `FPGA_S16.sdc`
   - [x] lint Verilator du top (`sim/lint_top.sh`), simulation carte SD → menu → jeu
   - [ ] compilation Quartus des deux révisions (rapports de Sebastien)
   - [ ] essai sur la carte
4. **Fiabilisation** : tous les jeux visés, sauvegardes NVRAM, flash `.jic`. *(à faire)*

## Cœur de référence

`jotego/jtcores`, commit **`3cd25f8bc47e4e1c1881bfdc6615a0822a2c1797`** (07/12/2026, HEAD de
`master` au moment de l'étude), licence **GPL v3 ou ultérieure** (en-têtes SPDX des fichiers).
Le projet entier sera donc sous GPL v3. Sous-modules nécessaires, épinglés par ce commit :

| Module | Commit | Rôle |
|---|---|---|
| `modules/jtframe` | (dans le dépôt) | SDRAM, chargement, CPU, vidéo, son |
| `modules/fx68k` | `1217ab8dc600de070c6adb71ea6fe69de8855362` | 68000 principal |
| `modules/jt51` | `2ca6601e6e69e1a3a529920506ee0657ccd30513` | YM2151 |
| `modules/jt7759` | `07f51a8dcc8fb20c6f022afca778f1305913fc68` | uPD7759 (16B) |
| `modules/jt8255` | `3bb5f7ea461fc7d72b847ec55ce997e5d5bc1754` | 8255 (16A) |

Le clone local `_sources/jtcores` (`--depth 1`) n'a **pas** ces sous-modules : il faudra
`git submodule update --init modules/fx68k modules/jt51 modules/jt7759 modules/jt8255` au jalon 2.

### Deux cœurs, pas un seul

Le dossier `cores/s16` ne couvre que le **System 16A** (`segas16a.cpp`). Le **System 16B** est le
cœur voisin `cores/s16b`, qui reprend les fichiers de `s16` compilés avec la macro `S16B`
(autre CPU principal `jts16b_main` avec le mappeur 315-5195, autre son `jts16b_snd` avec uPD7759,
autre plan de ROM). Les deux ne peuvent pas cohabiter dans une même image FPGA sans modifier le cœur.

Répartition des jeux visés (source MAME 0.287, `mame -listsource`) ; les 33 jeux parents sont
présents dans `X:\Mame_0287\roms` :

| Système | Jeux visés |
|---|---|
| **16A** (cœur `s16`), 7 | shinobi, fantzone, tetris, sdi, quartet, alexkidd, afighter |
| **16B** (cœur `s16b`), 25 | altbeast, goldnaxe, fantzn2x, eswat, wb3, aliensyn, defense, passsht, dunkshot, bayroute, aurail, cotton, ddux, exctleag, hwchamp, mvp, riotcity, sjryuko, sonicbom, timescan, tturf, wrestwar, aceattac, bullet, fpoint |
| **System 18**, 1 | bloxeed (`segas18.cpp`) : hors de ces deux cœurs |

Cas particuliers relevés dans les `mame2mra.toml` de jotego :

- **hwchamp** : écarté par jotego (« controls not mapped ») ;
- **tturf** : démarre en mode service, jotego publie **tturfu** à la place ;
- **aceattac** (16B) : ne démarre pas, jotego publie **aceattaca** (version 16A) ;
- **bloxeed** : System 18, il faudrait le cœur `s18` (non prévu) ;
- les versions 16A d'aliensyn, wb3, timescan, passsht, sjryuko (`aliensyn5`, `wb35`, `timescan1`,
  `passsht16a`, `sjryuko1`...) passent par le cœur 16A.

### Ce que le cœur attend de JTFRAME

| Élément | Chez MiSTer (JTFRAME) | Taille | Ici |
|---|---|---|---|
| ROM (68000, Z80, PCM, tuiles, sprites, clés) | SDRAM, 4 banques, fichier `.rom` à en-tête de 32 octets | 16A ~1,6 Mo, 16B ~4,3 Mo | SDRAM, même plan |
| RAM de travail 68000 (16 Ko, sauvée en NVRAM) | BRAM double port | 16 Ko | M9K |
| RAM vidéo (tuiles) + RAM étendue | SDRAM banque 0, `VRAM_OFFSET` = 0x10_0000 | 16A 64 Ko, 16B jusqu'à 512 Ko | SDRAM |
| Texte, palette, sprites | BRAM | 4 + 4 + 2 Ko | M9K |
| Tampons de ligne (sprites, plans) | BRAM | quelques Ko | M9K |
| Décodage FD1094 / FD1089, i8751, N7751 | BRAM (clés, ROM MCU) | 8 + 4 + 1 Ko | M9K |
| Horloges | `jtframe_pll6293` : clk48 = 50,3496 MHz, clk24 = 25,1748 MHz | | PLL depuis 50 MHz |
| SDRAM | même horloge que le cœur (`JTFRAME_SDRAM96` non défini) | 50,35 MHz | idem |
| Image | 320x224, 5 bits par couleur, pixel 6,2937 MHz, 60,02 Hz | | tampon M9K |

Le fichier `jts16_game_sdram.v` (arbitrage des 4 banques SDRAM, mixage son, NVRAM) n'est **pas
dans le dépôt** : il est généré par l'outil `jtframe` (Go) à partir de `cfg/mem.yaml`. Choix : le
générer une fois avec l'outil de jotego au même commit, et ranger le résultat dans `rtl/gen/`
avec sa provenance (le cœur dans `core/` reste intact).

### Cible JTFRAME de référence : MiST / SiDi

Comme demandé, la couche carte suit la cible `modules/jtframe/target/mist` (Cyclone III, SDRAM
32 Mo 16 bits pilotée directement par le FPGA, sans HPS) : `jtframe_mist_top.sv`,
`jtframe_mist_clocks.v` (PLL `jtframe_pll6293`) et `data_io.v` (chargement `ioctl`). On garde
`jtframe_board` / `jtframe_sdram64` et le module de jeu tels quels ; on remplace seulement
la vidéo (HDMI), les entrées (PS2), le chargement (menu PicoRV32 qui joue le rôle de `data_io`)
et l'OSD. La cible Neptuno du même dossier part, comme notre carte, d'un quartz de 50 MHz.

### Fichiers .rom, .mra et DIP

- `.mra` de jotego (dépôt `jotego/jtbin`), assemblés en `.rom` par mra-tools-c
  (`mra jeu.mra -z <dossier zip> -A`) dans `tools/make_roms.ps1`. Ce script vérifiera les CRC
  contre les zip MAME 0.287 et listera les jeux qui ne correspondent pas (jalon 2).
- Les DIP (vies, difficulté, bonus) sont décrits dans les `.mra` ; le cœur les reçoit sur
  `dipsw[23:0]`. Une page du menu les réglera ; leurs valeurs par défaut seront lues dans le `.mra`.

## Budget de blocs mémoire (M9K, 305 blocs)

Données de jotego (README du cœur) : 374 458 bits (16A) et 364 218 bits (16B) de BRAM, soit
~40 blocs en remplissage parfait. Estimation par mémoire, en arrondissant aux blocs :

| Usage | Blocs |
|---|---|
| RAM de travail 16 Ko (double port) | 16 |
| Texte 4 Ko + palette 4 Ko + sprites 2 Ko | 10 |
| Tampons de ligne (sprites, 2 plans) | ~6 |
| Clé FD1094 8 Ko + table FD1089 | 9 |
| i8751 (ROM 4 Ko + RAM) ; N7751 (16A) | 5 + 2 |
| Microcode fx68k (39 584 bits selon jotego) | ~6 |
| Z80 son 2 Ko, jt51, caches SDRAM | ~8 |
| **Cœur, sous-total** | **~60 à 70** |
| Menu (RAM PicoRV32 32 Ko + texte OSD), comme FPGA_SNES | ~34 |
| HDMI, effets d'écran, tables CRT | ~10 |
| **Image 320x224 en RGB 5-5-5** (71 680 points x 15 bits = 1,08 Mbit) | **~135** |
| **Total estimé** | **~240 à 250 / 305** |

Il reste environ 55 blocs de marge : le tampon d'image complet en M9K **tient**, sans réduire la
NVRAM. À confirmer par le rapport Quartus au jalon 3.

## Vidéo

- 320 x 2 = **640** : tient exactement dans 640 ; 224 x 2 = 448 lignes, centrées dans 480
  (16 lignes de bord en haut et en bas). Facteur entier 2, **pas besoin du 720p**.
- Tampon d'image unique en M9K (RGB 5-5-5, comme FPGA_SNES), HDMI 640x480 à 60 Hz libre :
  le jeu tourne à 60,02 Hz, d'où une image répétée ou sautée de temps en temps (comme sur la SNES).
- Repli possible si les M9K manquent : doubleur de lignes en 720x480p (15,734 kHz x 2 = 31,47 kHz,
  comme décrit dans le plan SNES), qui demande une horloge HDMI tirée de la même PLL que le cœur.

## Logique (LE)

| Partie | LE (estimation) |
|---|---|
| Cœur 16A / 16B (jotego : 22 149 / 23 073 LE) | ~23 000 |
| JTFRAME autour (SDRAM 4 banques, chargement, mixage son) | ~4 000 à 6 000 |
| Menu PicoRV32, SD, OSD, manettes PS2 | ~4 000 |
| HDMI + tampon d'image + effets d'écran | ~4 000 |
| **Total** | **~35 000 à 37 000 / 81 264** |

Le cœur ne rentre pas dans un MiST (24 624 LE, jotego le marque `JTFRAME_SKIP`), mais le 10CL080
en a plus de trois fois plus : **pas de risque de place**. Le risque est le **timing** : tout le
cœur et la SDRAM tournent à 50,35 MHz sur un FPGA de vitesse C8 (même classe que le Cyclone III
du MiST, où jotego signale des timings difficiles quand le FPGA est plein ; ici il sera à moitié vide).

## SDRAM

La W9825G6KH (32 Mo, 4 banques de 8 Mo, 8192 lignes x 512 colonnes, 16 bits) a la même géométrie
que le module 32 Mo de MiSTer : le contrôleur de JTFRAME (`jtframe_sdram64`, 4 banques entrelacées)
s'utilise tel quel, seul le brochage change. À 50,35 MHz on est très loin des 166 MHz de la puce.
Plan des ROM : jusqu'à ~4,3 Mo (16B), banques 0 à 3 comme dans `mem.yaml`. Les pièges connus du
projet restent valables (DRAM_DQ[11..15] en 2,5 V voulu, contraintes SDC relâchées comme MiSTer).

## Horloges

| Horloge | Fréquence | Source |
|---|---|---|
| clk48 (cœur + SDRAM) | 50,347 MHz (50 x 145 / 144 ; 50,3496 sur le PCB, écart 0,005 %) | PLL 1 depuis 50 MHz |
| clk24 (MCU i8751) | 25,1748 MHz | PLL 1 |
| Sortie horloge SDRAM | clk48 en phase par DDIO (réglage de la cible MiST, celui simulé) | PLL 1 |
| HDMI pixel / série | 25,2 / 126 MHz | PLL 2 (`pll_hdmi.v` du modèle) |

Les cadences du jeu (6 MHz pixel, 4 MHz FM, 640 kHz PCM, 8 MHz MCU) sont des `cen` tirés de
clk48 / clk24 par le cœur lui-même.

## Son

YM2151 (jt51) + PCM (N7751 en 16A, uPD7759 en 16B), mixés par le code généré de JTFRAME
(filtres et gains de `mem.yaml`), puis HDMI 48 kHz stéréo comme sur la SNES.

## Commandes

Deux manettes PS2 (J11) : joueurs 1 et 2, 3 boutons + START + pièce (SELECT). Limites :
Passing Shot et Quartet en 4 joueurs réduits à 2 ; SDI / Defense (trackball) sur le stick
analogique gauche si `ps2_pad` le lit, sinon sur la croix.

## Choix proposés (à valider)

1. **Deux images FPGA**, une par système, mêmes sources `rtl/` : révisions Quartus
   `FPGA_S16A` (sans macro) et `FPGA_S16B` (macro `S16B`). Le menu n'affiche que les jeux du
   système chargé. Changer de système = reprogrammer (`.sof`, ou `.jic` en flash).
2. **Ordre** : simulation de **Shinobi (16A, sans protection)** d'abord, parce que jotego fournit
   les sommes de contrôle de référence (`ver/regrun/shinobi.sha`) ; puis un jeu 16B
   (Altered Beast). Sur la carte, la version **16B** en premier (25 jeux sur 33).
3. **Tampon d'image complet en M9K** et HDMI 640x480, facteur 2 (aucun compromis nécessaire).
4. **Enveloppe JTFRAME générée** par l'outil `jtframe` (Go, dans WSL) et rangée dans `rtl/gen/`.
5. **ROM** : fichiers `.rom` faits par `tools/make_roms.ps1` à partir des `.mra` de jotego
   (dépôt `jotego/jtbin`) et des zip MAME 0.287. Les CRC des `.mra` correspondent à la version
   de MAME de jotego : quelques jeux peuvent demander un autre zip.
6. **Écartés** : bloxeed (System 18) et hwchamp (commandes non gérées par le cœur) ; tturf et
   aceattac remplacés par tturfu et aceattaca.

## Jalon 2 : constats

- **ROM manquantes** dans les zip MAME 0.287 du PC : `wb32` (epr-12098.a1, CRC d998e5e5) et
  `wb34` (epr-12128.a5, CRC b711372b). Ces deux versions de Wonder Boy III n'ont pas de `.rom` ;
  les 31 jeux retenus en ont tous un.
- **MAME 0.287** a renommé la région des tuiles 16B (`gfx1` → `tiles`) : `tools/make_mra.sh`
  corrige le `mame2mra.toml` de s16b dans une copie de travail (le cœur n'est pas modifié).
- **Remise à zéro** : `jtframe_reset` ne remet le contrôleur SDRAM à zéro que sur un front
  de `pll_locked`. Sans cela le registre de mode n'est jamais écrit et le 68000 lit de faux
  vecteurs. Dans `s16_top.sv`, `pll_locked` doit donc venir de la vraie sortie `locked` de la PLL.
- **Verilator** : les données écrites vers la SDRAM sortent sur `jtframe_board_sdram.din`
  (le port `.din` de `jtframe_board` n'existe pas) ; le banc les lit par chemin hiérarchique.
- Vitesse : environ 0,06 s de calcul par image (1 500 images ≈ 25 s de jeu en quelques minutes).

## Outils à installer pour le jalon 2 (installés)

Ni Verilator ni Go ne sont installés dans les WSL (`Ubuntu`, `Ubuntu-24.04`) de ce PC :
`sudo apt install verilator golang` dans Ubuntu-24.04 (Verilator 5.020, la version dont
CLAUDE.md décrit le piège).

## Jalon 3 : constats

- **Simulation carte SD → menu → jeu** (`sim/build.sh s16 menu`) : le menu PicoRV32 lit une
  image FAT32 (`sim/make_sd_image.py`), trouve `ARCADE/boot.rom`, lit `boot.dsw` (DIP fcff
  pour Shinobi), envoie les 1 590 304 octets en 4,6 s simulées par `s16_loader`, puis Shinobi
  atteint son écran titre comme au jalon 2. Même chose en 16B (`s16b menu`) : Altered Beast
  (4 497 440 octets, DIP fdff) chargé en 12,9 s simulées, écran titre et démo. Le chargement
  tourne à ~350 Ko/s (lecture SD octet par octet du PicoRV32) : environ 13 s pour les plus gros jeux.
- Le message `SDRAM rd/wr inputs should be zero during initialization` de JTFRAME apparaît aussi
  avec le banc du jalon 2 (au démarrage) : sans effet sur la suite.
- Horloge SDRAM : en phase avec clk48 (réglage de la cible MiST de JTFRAME, celui qui est
  simulé), et non inversée comme dans FPGA_SNES dont le contrôleur est différent.
- Mémoire du menu : firmware 15,5 Ko + variables ≈ 28 Ko sur 32 (pile 4 Ko) ; fichier `.dsw`
  limité à 1,5 Ko et 24 réglages.
- hdl-util/hdmi ne passe pas Verilator 5.020 (constantes réelles) : `sim/lint_top.sh` le
  remplace par un modèle vide ; il est compilé tel quel par Quartus comme dans FPGA_SNES.
