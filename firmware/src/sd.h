#ifndef SD_H
#define SD_H
#include <stdint.h>

// Resultats de sd_init
#define SD_OK        0
#define SD_NO_CARD  -1   // pas de reponse a CMD0
#define SD_BAD_CARD -2   // carte qui refuse l'initialisation
#define SD_IO_ERR   -3

extern int sd_hc;            // 1 = SDHC/SDXC (adressage par bloc)
int sd_init(void);
int sd_read(uint32_t lba, uint8_t *buf);   // lit un secteur de 512 octets, 0 = ok
#endif
