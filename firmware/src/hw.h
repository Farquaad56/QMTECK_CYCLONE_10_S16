// Registres du systeme de menu (rtl/menu/menu_system.sv), repris de FPGA_SNES
#ifndef HW_H
#define HW_H
#include <stdint.h>

#define REG(a) (*(volatile uint32_t *)(a))

#define SPI_DATA  REG(0x10000000)   // E : envoie un octet   L : dernier octet recu
#define SPI_CTRL  REG(0x10000004)   // b0 = CS actif, b15..8 = diviseur SCK
#define SPI_XFER  REG(0x10000008)   // L : envoie 0xFF, rend l'octet recu
#define INPUT     REG(0x10000010)   // boutons, voir BTN_*
#define CLK_HZ    REG(0x10000014)
#define DN_ADDR   REG(0x10000020)
#define DN_DATA   REG(0x10000024)   // E : octet vers le coeur, adresse + 1
#define SYS_CTRL  REG(0x10000028)
#define CORE_CFG  REG(0x1000002C)
#define LEDS      REG(0x10000030)
#define CORE_DIP  REG(0x10000034)   // DIP du jeu (32 bits, lus par le coeur)
#define CORE_ID   REG(0x10000038)   // L : 0x1600016A (System 16A) ou 0x1600016B (16B)

#define OSD_BASE  ((volatile uint32_t *)0x20000000)  // case (ligne*64 + colonne)

// SYS_CTRL
#define SYS_CORE_RESET  1u
#define SYS_OSD_VISIBLE 2u
#define SYS_CORE_PAUSE  4u

// INPUT (1 = appuye) : les deux manettes sont combinees
#define BTN_UP       (1u << 0)
#define BTN_DOWN     (1u << 1)
#define BTN_LEFT     (1u << 2)
#define BTN_RIGHT    (1u << 3)
#define BTN_CROSS    (1u << 4)
#define BTN_CIRCLE   (1u << 5)
#define BTN_SQUARE   (1u << 6)
#define BTN_TRIANGLE (1u << 7)
#define BTN_START    (1u << 8)
#define BTN_SELECT   (1u << 9)
#define BTN_L1       (1u << 10)
#define BTN_R1       (1u << 11)
#define BTN_KEY1     (1u << 12)   // bouton KEY1 de la carte (brut, non filtre)
#define BTN_PAD_A    (1u << 13)   // manette 1 presente
#define BTN_PAD_B    (1u << 14)   // manette 2 presente
#define BTN_SD_CD    (1u << 15)   // broche "carte detectee" du support SD (niveau brut)

static inline uint32_t cycles(void)
{
    uint32_t c;
    __asm__ volatile("rdcycle %0" : "=r"(c));
    return c;
}

uint32_t millis(void);
void delay_ms(uint32_t ms);

#endif
