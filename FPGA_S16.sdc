# FPGA_S16 - contraintes de timing (révisions FPGA_S16A et FPGA_S16B)

# Horloge carte 50 MHz
create_clock -name sys_clk -period 20.000 [get_ports {sys_clk}]

# PLL : clk48 50,35 MHz et clk24 (jeu, SDRAM, menu), 25,2 et 126 MHz (HDMI)
derive_pll_clocks
derive_clock_uncertainty

set clk48 {u_pll_s16|altpll_component|auto_generated|pll1|clk[0]}

# Horloge audio 48 kHz (registre diviseur dans le domaine pixel)
create_clock -name clk_audio -period 20833.333 [get_registers {clk_audio}]

# Les domaines jeu, HDMI et audio sont indépendants : les passages se font par le
# tampon d'image double horloge et par des doubles bascules. clk48 et clk24 viennent
# de la même PLL, en phase : leurs passages sont analysés normalement.
set_clock_groups -asynchronous \
    -group [get_clocks {*u_pll_s16*}] \
    -group [get_clocks {*u_pll_hdmi*}] \
    -group [get_clocks {clk_audio}]

# ------------------------------------------------------------------ SDRAM
# Comme la cible MiST de JTFRAME (target/mist/syn/sdram_clk.sdc) : la puce reçoit clk48
# en phase (sortie DDIO, rtl/s16_top.sv), le contrôleur lit les données deux cycles après.
create_generated_clock -name SDRAM_CLK -source [get_pins $clk48] -divide_by 1 [get_ports {DRAM_CLK}]

# tAC 6 ns et tOH 3 ns (lecture), tDS 1,5 ns et tDH 0,8 ns (écriture), fiche W9825G6KH
set_input_delay  -clock SDRAM_CLK -max 6   [get_ports {DRAM_DQ[*]}]
set_input_delay  -clock SDRAM_CLK -min 3   [get_ports {DRAM_DQ[*]}]
set_output_delay -clock SDRAM_CLK -max 1.5 \
    [get_ports {DRAM_ADDR[*] DRAM_BA[*] DRAM_CKE DRAM_UDQM DRAM_LDQM DRAM_DQ[*] DRAM_CAS_N DRAM_CS_N DRAM_RAS_N DRAM_WE_N}]
set_output_delay -clock SDRAM_CLK -min -0.8 \
    [get_ports {DRAM_ADDR[*] DRAM_BA[*] DRAM_CKE DRAM_UDQM DRAM_LDQM DRAM_DQ[*] DRAM_CAS_N DRAM_CS_N DRAM_RAS_N DRAM_WE_N}]

set_multicycle_path -hold -end -from [get_clocks {SDRAM_CLK}] -to [get_clocks $clk48] 2
set_multicycle_path -setup -end -from [get_keepers {DRAM_DQ[*]}] -to [get_keepers {*|jtframe_sdram64:u_sdram|dout[*]}] 2

# ------------------------------------------------------------------ JTFRAME
# reset du domaine ROM (comme target/mist/syn/mist_io.sdc)
set_false_path -to [get_keepers -nowarn {*|jtframe_sync:*|synchronizer[*].s[0]}]

# ------------------------------------------------------------------ E/S lentes
# Boutons, manettes et LED : signaux lents, asynchrones
set_false_path -from [get_ports {sys_rst_n key_1}]
set_false_path -from [get_ports {ps2a_miso ps2b_miso}]
set_false_path -to   [get_ports {led_1 ps2a_cs_n ps2a_mosi ps2a_sclk ps2b_cs_n ps2b_mosi ps2b_sclk seg_n[*] seg_dig[*]}]

# Carte SD : SPI à 12 MHz au plus, sorties et entrée registrées ; MISO est lu une
# demi-période SCK entière après le front de la carte (voir rtl/menu/sd_spi.sv)
set_false_path -from [get_ports {sd_miso sd_cd}]
set_false_path -to   [get_ports {sd_cs_n sd_sck sd_mosi}]
