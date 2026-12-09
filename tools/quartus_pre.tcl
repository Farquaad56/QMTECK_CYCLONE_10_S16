# Lancé par Quartus avant chaque compilation (PRE_FLOW_SCRIPT_FILE des .qsf) :
# copie à la racine du projet les fichiers lus par $readmem avec un chemin relatif
# (fx68k, jt8051, police et filtre audio de JTFRAME), communs aux révisions 16A et 16B.
foreach f {core/modules/fx68k/hdl/microrom.mem core/modules/fx68k/hdl/nanorom.mem
           core/modules/jtframe/bin/font0.hex
           core/modules/jtframe/hdl/cpu/j68/j68_dec.mem core/modules/jtframe/hdl/cpu/j68/j68_dec_c.mem
           core/modules/jtframe/hdl/cpu/j68/j68_ram_c.mem
           rtl/gen/s16/jt8051.uc rtl/gen/s16/fir_192k_4k.hex} {
    file copy -force $f [file tail $f]
}
post_message "FPGA_S16 : fichiers d'initialisation copiés à la racine du projet"
