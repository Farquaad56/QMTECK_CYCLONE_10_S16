/* Tout en RAM : 32 Ko a l'adresse 0, pile en haut */
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 32K }
ENTRY(_start)
SECTIONS
{
    .text : { KEEP(*(.text.start)) *(.text*) } > RAM
    .rodata : { *(.rodata*) *(.srodata*) } > RAM
    .data : { *(.data*) *(.sdata*) } > RAM
    .bss (NOLOAD) : {
        . = ALIGN(4); __bss_start = .;
        *(.bss*) *(.sbss*) *(COMMON)
        . = ALIGN(4); __bss_end = .;
    } > RAM
    __stack_bottom = 0x8000 - 4096;
    ASSERT(__bss_end <= __stack_bottom, "Firmware trop gros : moins de 4 Ko pour la pile")
}
