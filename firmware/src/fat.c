// Lecture seule de FAT16 / FAT32 (partition MBR ou carte sans table de partitions)
#include "hw.h"
#include "sd.h"
#include "fat.h"

int fat_type;
uint32_t fat_serial;
static uint32_t fat_lba, data_lba, root_lba, root_secs, root_clus, spc, n_clusters;

static uint8_t buf[512] __attribute__((aligned(4)));
static uint8_t fatbuf[512] __attribute__((aligned(4)));
static uint32_t fatbuf_lba = 0xFFFFFFFF;

static uint16_t le16(const uint8_t *p) { return p[0] | (p[1] << 8); }
static uint32_t le32(const uint8_t *p) { return p[0] | (p[1] << 8) | (p[2] << 16) | ((uint32_t)p[3] << 24); }

static int is_vbr(const uint8_t *b)
{
    if (b[510] != 0x55 || b[511] != 0xAA) return 0;
    if (b[0] != 0xEB && b[0] != 0xE9) return 0;
    if (b[3] == 'E' && b[4] == 'X' && b[5] == 'F' && b[6] == 'A' && b[7] == 'T') return 1;
    uint16_t bps = le16(b + 11);
    uint8_t s = b[13];
    return (bps == 512 || bps == 1024 || bps == 2048 || bps == 4096) && s && !(s & (s - 1)) && b[16];
}

int fat_mount(void)
{
    uint32_t base = 0;
    fatbuf_lba = 0xFFFFFFFF;
    if (sd_read(0, buf)) return FAT_IO;
    if (buf[510] != 0x55 || buf[511] != 0xAA) return FAT_NOFS;
    if (!is_vbr(buf)) {                       // table de partitions : premiere partition FAT
        int found = 0;
        for (int i = 0; i < 4 && !found; i++) {
            const uint8_t *p = buf + 446 + 16 * i;
            uint8_t t = p[4];
            if (t == 0x04 || t == 0x06 || t == 0x0E || t == 0x0B || t == 0x0C || t == 0x07) {
                base = le32(p + 8);
                found = 1;
            }
        }
        if (!found) return FAT_NOFS;
        if (sd_read(base, buf)) return FAT_IO;
        if (!is_vbr(buf)) return FAT_NOFS;
    }
    if (buf[3] == 'E' && buf[4] == 'X' && buf[5] == 'F') return FAT_EXFAT;
    if (le16(buf + 11) != 512) return FAT_BADSECT;

    spc = buf[13];
    uint32_t reserved = le16(buf + 14);
    uint32_t nfats = buf[16];
    uint32_t root_ent = le16(buf + 17);
    uint32_t total = le16(buf + 19);
    if (!total) total = le32(buf + 32);
    uint32_t fatsz = le16(buf + 22);
    if (!fatsz) fatsz = le32(buf + 36);

    fat_lba = base + reserved;
    root_lba = fat_lba + nfats * fatsz;
    root_secs = (root_ent * 32 + 511) / 512;
    data_lba = root_lba + root_secs;
    n_clusters = (total - (data_lba - base)) / spc;
    if (n_clusters < 4085) return FAT_NOFS;   // FAT12 : non gere
    if (n_clusters < 65525) {
        fat_type = 16;
        root_clus = 0;
        fat_serial = le32(buf + 39);
    } else {
        fat_type = 32;
        root_clus = le32(buf + 44);
        fat_serial = le32(buf + 67);
    }
    return FAT_OK;
}

static uint32_t clus_lba(uint32_t c) { return data_lba + (c - 2) * spc; }

// cluster suivant, 0 = fin de chaine (ou erreur)
static uint32_t next_cluster(uint32_t c)
{
    uint32_t off = fat_type == 16 ? c * 2 : c * 4;
    uint32_t lba = fat_lba + (off >> 9);
    if (lba != fatbuf_lba) {
        if (sd_read(lba, fatbuf)) { fatbuf_lba = 0xFFFFFFFF; return 0; }
        fatbuf_lba = lba;
    }
    off &= 511;
    uint32_t n;
    if (fat_type == 16) {
        n = le16(fatbuf + off);
        if (n >= 0xFFF7) return 0;
    } else {
        n = le32(fatbuf + off) & 0x0FFFFFFF;
        if (n >= 0x0FFFFFF7) return 0;
    }
    if (n < 2 || n >= n_clusters + 2) return 0;
    return n;
}

static char lower(char c) { return (c >= 'A' && c <= 'Z') ? c + 32 : c; }

int fat_list(uint32_t cluster, fat_cb cb, void *ctx)
{
    char lfn[NAME_MAX_LEN + 1];
    int lfn_ok = 0;                           // 1 = nom long en cours, valide
    uint8_t lfn_sum = 0, lfn_next = 0;
    int kept = 0;

    int fixed_root = (cluster == 0 && fat_type == 16);
    if (cluster == 0) cluster = root_clus;
    uint32_t sec_in = 0;                      // secteur dans le cluster (ou dans la racine fixe)

    for (;;) {
        uint32_t lba;
        if (fixed_root) {
            if (sec_in >= root_secs) break;
            lba = root_lba + sec_in;
        } else {
            if (sec_in >= spc) {
                cluster = next_cluster(cluster);
                if (!cluster) break;
                sec_in = 0;
            }
            lba = clus_lba(cluster) + sec_in;
        }
        sec_in++;
        if (sd_read(lba, buf)) return FAT_IO;

        for (int i = 0; i < 512; i += 32) {
            const uint8_t *d = buf + i;
            uint8_t attr = d[11];
            if (d[0] == 0x00) return kept;     // fin du dossier
            if (d[0] == 0xE5) { lfn_ok = 0; continue; }
            if (attr == 0x0F) {               // morceau de nom long
                uint8_t seq = d[0] & 0x1F;
                if (d[0] & 0x40) {
                    lfn_ok = 1;
                    lfn_sum = d[13];
                    for (int k = 0; k <= NAME_MAX_LEN; k++) lfn[k] = 0;
                } else if (!lfn_ok || seq != lfn_next || d[13] != lfn_sum) {
                    lfn_ok = 0;
                    continue;
                }
                lfn_next = seq - 1;
                static const uint8_t pos[13] = {1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30};
                for (int k = 0; k < 13; k++) {
                    int idx = (seq - 1) * 13 + k;
                    uint16_t u = le16(d + pos[k]);
                    if (idx < NAME_MAX_LEN && u != 0x0000 && u != 0xFFFF)
                        lfn[idx] = u < 256 ? (char)u : '?';
                }
                continue;
            }
            if (attr & 0x08) { lfn_ok = 0; continue; }       // nom de volume

            fat_entry e;
            uint8_t sum = 0;
            for (int k = 0; k < 11; k++) sum = (uint8_t)(((sum & 1) << 7) + (sum >> 1) + d[k]);
            int n = 0;
            if (lfn_ok && lfn_next == 0 && sum == lfn_sum) {
                for (; n < NAME_MAX_LEN && lfn[n]; n++) e.name[n] = lfn[n];
            } else {                                         // nom court 8.3
                for (int k = 0; k < 8 && d[k] != ' '; k++)
                    e.name[n++] = (d[12] & 0x08) ? lower(d[k]) : d[k];
                if (d[0] == 0x05) e.name[0] = (char)0xE5;
                if (d[8] != ' ') {
                    e.name[n++] = '.';
                    for (int k = 8; k < 11 && d[k] != ' '; k++)
                        e.name[n++] = (d[12] & 0x10) ? lower(d[k]) : d[k];
                }
            }
            e.name[n] = 0;
            lfn_ok = 0;

            e.is_dir = (attr & 0x10) != 0;
            e.cluster = le16(d + 26) | (fat_type == 32 ? (uint32_t)le16(d + 20) << 16 : 0);
            e.size = le32(d + 28);
            if (cb(&e, ctx)) kept++;
        }
    }
    return kept;
}

int fat_read(const fat_entry *e, fat_sink sink, void *ctx)
{
    uint32_t left = e->size, c = e->cluster;
    while (left) {
        if (c < 2) return FAT_IO;
        for (uint32_t s = 0; s < spc && left; s++) {
            if (sd_read(clus_lba(c) + s, buf)) return FAT_IO;
            uint32_t n = left < 512 ? left : 512;
            if (sink(buf, n, ctx)) return FAT_IO;
            left -= n;
        }
        if (left) c = next_cluster(c);
    }
    return FAT_OK;
}

int fat_read_at(const fat_entry *e, uint32_t off, uint8_t *dst, uint32_t n)
{
    if (off + n > e->size || off + n < off) return FAT_IO;
    uint32_t cbytes = spc * 512u, c = e->cluster;
    for (uint32_t skip = off / cbytes; skip; skip--) {   // suit la chaine jusqu'au bon cluster
        if (c < 2) return FAT_IO;
        c = next_cluster(c);
    }
    uint32_t pos = off % cbytes;
    while (n) {
        if (c < 2) return FAT_IO;
        if (sd_read(clus_lba(c) + pos / 512u, buf)) return FAT_IO;
        uint32_t o = pos % 512u, k = 512u - o;
        if (k > n) k = n;
        for (uint32_t i = 0; i < k; i++) *dst++ = buf[o + i];
        n -= k; pos += k;
        if (pos == cbytes) { pos = 0; if (n) c = next_cluster(c); }
    }
    return FAT_OK;
}
