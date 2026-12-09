#ifndef FAT_H
#define FAT_H
#include <stdint.h>

#define FAT_OK        0
#define FAT_IO       -1
#define FAT_NOFS     -2   // ni FAT16 ni FAT32
#define FAT_EXFAT    -3
#define FAT_BADSECT  -4   // secteurs != 512 octets

#define NAME_MAX_LEN 63

typedef struct {
    char     name[NAME_MAX_LEN + 1];  // Latin-1
    uint8_t  is_dir;
    uint32_t cluster;                 // 0 = racine
    uint32_t size;
} fat_entry;

extern int fat_type;                  // 16 ou 32
extern uint32_t fat_serial;           // numero de serie du volume
int fat_mount(void);
// Lit un dossier (cluster 0 = racine). Appelle keep() pour chaque entree ;
// rend le nombre d'entrees gardees ou une erreur < 0.
typedef int (*fat_cb)(const fat_entry *e, void *ctx);
int fat_list(uint32_t cluster, fat_cb cb, void *ctx);
// Lit un fichier secteur par secteur : sink(donnees, nb_octets) ; 0 = ok
typedef int (*fat_sink)(const uint8_t *data, uint32_t n, void *ctx);
int fat_read(const fat_entry *e, fat_sink sink, void *ctx);
// Lit n octets a partir de off (acces au hasard, pour l'en-tete SNES) ; 0 = ok
int fat_read_at(const fat_entry *e, uint32_t off, uint8_t *dst, uint32_t n);
#endif
