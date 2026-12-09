// Carte SD en mode SPI : initialisation et lecture de secteurs (CMD17)
#include "hw.h"
#include "sd.h"

int sd_hc;
static uint32_t spi_div;            // diviseur SCK en lecture (0 = 12 MHz)

static void cs(int on, uint32_t div) { SPI_CTRL = (div << 8) | (on ? 1u : 0u); }
static uint8_t xfer(uint8_t b) { SPI_DATA = b; return (uint8_t)SPI_DATA; }
static uint8_t rd(void) { return (uint8_t)SPI_XFER; }

static uint8_t cmd(uint8_t c, uint32_t arg, uint8_t crc)
{
    rd();                                       // un octet de garde avant la commande
    xfer(0x40 | c);
    xfer(arg >> 24); xfer(arg >> 16); xfer(arg >> 8); xfer(arg);
    xfer(crc);
    uint8_t r = 0xFF;
    for (int i = 0; i < 10 && (r & 0x80); i++) r = rd();
    return r;
}

static void deselect(uint32_t div) { cs(0, div); rd(); }

int sd_init(void)
{
    const uint32_t slow = 31;                   // 24,6 MHz / 64 = 384 kHz
    sd_hc = 0;
    cs(0, slow);
    for (int i = 0; i < 10; i++) rd();          // >= 74 coups d'horloge, CS inactif

    uint8_t r = 0xFF;
    for (int i = 0; i < 20 && r != 0x01; i++) {  // CMD0 : passage en mode SPI
        cs(1, slow);
        r = cmd(0, 0, 0x95);
        deselect(slow);
    }
    if (r != 0x01) return SD_NO_CARD;

    cs(1, slow);
    int v2 = 0;
    r = cmd(8, 0x1AA, 0x87);                    // CMD8 : carte SD version 2 ?
    if (r == 0x01) {
        uint8_t ocr[4];
        for (int i = 0; i < 4; i++) ocr[i] = rd();
        if (ocr[2] != 0x01 || ocr[3] != 0xAA) { deselect(slow); return SD_BAD_CARD; }
        v2 = 1;
    }
    deselect(slow);

    uint32_t t0 = millis();                     // ACMD41 jusqu'a la fin de l'initialisation (1 s)
    do {
        cs(1, slow);
        cmd(55, 0, 0x01);
        r = cmd(41, v2 ? 0x40000000u : 0, 0x01);
        deselect(slow);
    } while (r == 0x01 && millis() - t0 < 1000);
    if (r != 0x00) return SD_BAD_CARD;

    if (v2) {                                   // CMD58 : bit CCS = carte haute capacite
        cs(1, slow);
        r = cmd(58, 0, 0x01);
        uint8_t ocr0 = rd();
        rd(); rd(); rd();
        deselect(slow);
        if (r != 0x00) return SD_BAD_CARD;
        sd_hc = (ocr0 & 0x40) != 0;
    }
    if (!sd_hc) {                               // SDSC : blocs de 512 octets
        cs(1, slow);
        r = cmd(16, 512, 0x01);
        deselect(slow);
        if (r != 0x00) return SD_BAD_CARD;
    }
    spi_div = 0;
    return SD_OK;
}

static int read_once(uint32_t lba, uint8_t *buf)
{
    cs(1, spi_div);
    uint8_t r = cmd(17, sd_hc ? lba : lba << 9, 0x01);
    if (r != 0x00) { deselect(spi_div); return -1; }
    uint32_t t0 = millis();
    do r = rd(); while (r == 0xFF && millis() - t0 < 200);
    if (r != 0xFE) { deselect(spi_div); return -2; }
    for (int i = 0; i < 512; i++) buf[i] = rd();
    rd(); rd();                                 // CRC (ignore)
    deselect(spi_div);
    return 0;
}

int sd_read(uint32_t lba, uint8_t *buf)
{
    for (int tries = 0; tries < 4; tries++) {
        if (read_once(lba, buf) == 0) return 0;
        if (spi_div < 3) spi_div++;             // erreur : on ralentit (12 -> 6 -> 4 -> 3 MHz)
    }
    return SD_IO_ERR;
}
