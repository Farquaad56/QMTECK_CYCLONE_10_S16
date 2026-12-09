// Menu de chargement des jeux depuis la carte SD (FPGA_S16, repris de FPGA_SNES,
// FPGA_NES et FPGA_PacMan)
//
// Ecran 40 x 30. Manette : haut/bas = choisir, gauche/droite = page, croix ou START =
// ouvrir / charger, rond = dossier parent, L2 ou R2 = fermer / rouvrir le menu (si un jeu
// tourne ; le materiel les presente au firmware sur le bit BTN_L1),
// SELECT = options video (scanlines, masque, couleur, mires de reglage),
// triangle = DIP du jeu charge (fichier <jeu>.dsw a cote du .rom, fait par tools/make_roms.ps1).
// Bouton KEY1 de la carte : appui court = suivant, appui long (1 s) = ouvrir / charger.
#include "hw.h"
#include "sd.h"
#include "fat.h"

// ------------------------------------------------------------------ reglages du coeur
#define CORE_NAME     "SYSTEM 16"
#define START_DIR     "ARCADE"        // dossier ouvert au demarrage s'il existe
#define ROM_EXT       ".rom"          // fichiers .rom de JTFRAME (mra-tools-c)
#define DSW_EXT       ".dsw"
#define BOOT_FILE     "boot.rom"      // charge tout seul au demarrage s'il existe
// Place en SDRAM : 32 Mo, les jeux System 16 en prennent moins de 4
#define ROM_MAX_SIZE  (32u * 1024u * 1024u)

// petit formateur : ajoute s puis le nombre n (base 10) a buf, rend la position
static int cat_str(char *buf, int i, const char *s) { while (*s) buf[i++] = *s++; buf[i] = 0; return i; }
static int cat_num(char *buf, int i, uint32_t n)
{
    char t[10]; int k = 0;
    do { t[k++] = '0' + n % 10; n /= 10; } while (n);
    while (k) buf[i++] = t[--k];
    buf[i] = 0;
    return i;
}

// ------------------------------------------------------------------ temps
static uint32_t ms_now, ms_last_cyc, ms_frac, cyc_per_ms;
uint32_t millis(void)
{
    uint32_t c = cycles();
    ms_frac += c - ms_last_cyc;
    ms_last_cyc = c;
    while (ms_frac >= cyc_per_ms) { ms_frac -= cyc_per_ms; ms_now++; }
    return ms_now;
}
void delay_ms(uint32_t ms) { uint32_t t = millis(); while (millis() - t < ms) ; }

void *memset(void *d, int c, unsigned n) { uint8_t *p = d; while (n--) *p++ = (uint8_t)c; return d; }
void *memcpy(void *d, const void *s, unsigned n)
{
    if ((((uintptr_t)d | (uintptr_t)s | n) & 3) == 0) {         // copie par mots si alignee
        uint32_t *p = d; const uint32_t *q = s;
        for (n >>= 2; n; n--) *p++ = *q++;
        return d;
    }
    uint8_t *p = d; const uint8_t *q = s;
    while (n--) *p++ = *q++;
    return d;
}

// ------------------------------------------------------------------ ecran
#define COLS 40
#define ROWS 30
#define C_WHITE  0x000
#define C_YELLOW 0x100
#define C_CYAN   0x200
#define C_GRAY   0x300
#define INV      0x400

static void put(int r, int c, uint8_t ch, uint32_t attr)
{
    if (r >= 0 && r < ROWS && c >= 0 && c < COLS) OSD_BASE[r * 64 + c] = attr | ch;
}
static void fill_row(int r, uint32_t attr) { for (int c = 0; c < COLS; c++) put(r, c, ' ', attr); }
static void cls(void) { for (int r = 0; r < ROWS; r++) fill_row(r, C_WHITE); }

// texte UTF-8 (sources) ou Latin-1 (noms de fichiers) -> police Latin-1 ; rend la colonne suivante
static int print(int r, int c, const char *s, uint32_t attr, int utf8)
{
    const uint8_t *p = (const uint8_t *)s;
    while (*p && c < COLS) {
        uint32_t ch = *p++;
        if (utf8 && ch >= 0xC0) {
            uint32_t u;
            if ((ch & 0xE0) == 0xC0) { u = (ch & 0x1F) << 6 | (*p++ & 0x3F); }
            else if ((ch & 0xF0) == 0xE0) { u = (ch & 0x0F) << 12 | (p[0] & 0x3F) << 6 | (p[1] & 0x3F); p += 2; }
            else { u = '?'; while ((*p & 0xC0) == 0x80) p++; }
            ch = u == 0x2588 ? 0x88 : u < 256 ? u : '?';     // U+2588 = bloc plein
        }
        put(r, c++, (uint8_t)ch, attr);
    }
    return c;
}
#define say(r, c, s, a) print(r, c, s, a, 1)

static void center(int r, const char *s, uint32_t attr)
{
    int n = 0;
    for (const uint8_t *p = (const uint8_t *)s; *p; p++) if ((*p & 0xC0) != 0x80) n++;
    say(r, (COLS - n) / 2, s, attr);
}

static char *utoa(uint32_t v, char *end)       // ecrit a rebours, rend le debut
{
    *end = 0;
    do { *--end = '0' + v % 10; v /= 10; } while (v);
    return end;
}

#define LIST_TOP  3
#define LIST_ROWS 23
#define ROW_HELP1 27
#define ROW_HELP2 28
#define ROW_STAT  29

static void status(const char *s, uint32_t attr)
{
    fill_row(ROW_STAT, C_WHITE);
    say(ROW_STAT, 1, s, attr);
}

// ------------------------------------------------------------------ dossier courant
#define MAX_ENTRIES 120                // limite par la RAM du processeur (32 Ko)
static fat_entry ent_store[MAX_ENTRIES];
static uint8_t order[MAX_ENTRIES];                 // indices des entrees, dans l'ordre affiche
#define E(i) (ent_store[order[i]])
static int n_entries, truncated;
static char path[80];
static int depth;
static uint32_t cur_dir;             // cluster du dossier affiche (0 = racine)

static char low(char c) { return (c >= 'A' && c <= 'Z') ? c + 32 : c; }
static int ends_with(const char *s, const char *ext)
{
    int n = 0, m = 0;
    while (s[n]) n++;
    while (ext[m]) m++;
    if (n < m) return 0;
    for (int i = 0; i < m; i++) if (low(s[n - m + i]) != low(ext[i])) return 0;
    return 1;
}
static int same_name(const char *a, const char *b)
{
    while (*a && *b) if (low(*a++) != low(*b++)) return 0;
    return *a == *b;
}
static int cmp(const fat_entry *a, const fat_entry *b)
{
    int pa = (a->name[0] == '.') ? 0 : a->is_dir ? 1 : 2;
    int pb = (b->name[0] == '.') ? 0 : b->is_dir ? 1 : 2;
    if (pa != pb) return pa - pb;
    const char *x = a->name, *y = b->name;
    while (*x && low(*x) == low(*y)) { x++; y++; }
    return (uint8_t)low(*x) - (uint8_t)low(*y);
}

static int keep(const fat_entry *e, void *ctx)
{
    (void)ctx;
    if (e->name[0] == '.' && !(e->name[1] == '.' && e->name[2] == 0)) return 0;  // ".", fichiers caches macOS
    if (e->name[0] == '.' && depth == 0) return 0;
    if (!e->is_dir && !ends_with(e->name, ROM_EXT)) return 0;
    if (n_entries >= MAX_ENTRIES) { truncated = 1; return 0; }
    // rangement, puis insertion triee de son indice
    int k = n_entries++;
    ent_store[k] = *e;
    int i = k;
    while (i > 0 && cmp(e, &ent_store[order[i - 1]]) < 0) { order[i] = order[i - 1]; i--; }
    order[i] = (uint8_t)k;
    return 1;
}

static int load_dir(uint32_t cluster)
{
    cur_dir = cluster;
    n_entries = 0;
    truncated = 0;
    int r = fat_list(cluster, keep, 0);
    return r < 0 ? r : 0;
}

static void path_push(const char *name)
{
    int n = 0;
    while (path[n]) n++;
    if (n > 1 || path[0] != '/') path[n++] = '/';
    for (int i = 0; name[i] && n < (int)sizeof(path) - 1; i++) path[n++] = name[i];
    path[n] = 0;
}
static void path_pop(void)
{
    int n = 0;
    while (path[n]) n++;
    while (n > 1 && path[n - 1] != '/') n--;
    if (n > 1) n--;
    path[n] = 0;
}

// ------------------------------------------------------------------ affichage du menu
static int sel, top;
static int game_loaded;

static void draw_frame(void)
{
    cls();
    fill_row(0, C_CYAN | INV);
    say(0, 1, "FPGA " CORE_NAME " - carte SD", C_CYAN | INV);
    for (int c = 0; c < COLS; c++) { put(2, c, 0x80 + 1, C_GRAY); put(ROW_HELP1 - 1, c, 0x80 + 1, C_GRAY); }
    say(ROW_HELP1, 1, "Croix/START: charger  Rond: retour", C_GRAY);
    say(ROW_HELP2, 1, game_loaded ? "L2/R2: jeu SELECT: vidéo Triangle: DIP" : "KEY1: suivant/charger  SELECT: vidéo", C_GRAY);
}

static void draw_list(void)
{
    fill_row(1, C_WHITE);
    print(1, 1, path, C_YELLOW, 0);
    if (sel < top) top = sel;
    if (sel >= top + LIST_ROWS) top = sel - LIST_ROWS + 1;
    for (int i = 0; i < LIST_ROWS; i++) {
        int r = LIST_TOP + i, k = top + i;
        fill_row(r, C_WHITE);
        if (k >= n_entries) continue;
        const fat_entry *e = &E(k);
        uint32_t a = e->is_dir ? C_CYAN : C_WHITE;
        if (k == sel) { a = C_YELLOW | INV; fill_row(r, a); }
        int c = 1;
        if (e->is_dir) c = print(r, c, "[", a, 0);
        c = print(r, c, e->name, a, 0);
        if (e->is_dir) print(r, c, "]", a, 0);
        if (c >= COLS) put(r, COLS - 1, '>', a);
    }
    if (n_entries == 0) center(LIST_TOP + 2, "(aucun fichier " ROM_EXT " ici)", C_GRAY);
    // indicateurs de defilement
    if (top > 0) put(LIST_TOP, COLS - 1, '^', C_GRAY);
    if (top + LIST_ROWS < n_entries) put(LIST_TOP + LIST_ROWS - 1, COLS - 1, 'v', C_GRAY);
}

static void show_count(void)
{
    char b[12];
    fill_row(ROW_STAT, C_WHITE);
    int c = print(ROW_STAT, 1, utoa(n_entries, b + 11), C_GRAY, 0);
    c = say(ROW_STAT, c, n_entries > 1 ? " entrées" : " entrée", C_GRAY);
    if (truncated) say(ROW_STAT, c, " (liste tronquée)", C_YELLOW);
    const char *t = sd_hc ? "  SDHC" : "  SD";
    c = print(ROW_STAT, COLS - 12, t, C_GRAY, 0);
    print(ROW_STAT, c, fat_type == 32 ? " FAT32" : " FAT16", C_GRAY, 0);
}

// ------------------------------------------------------------------ chargement
// Le fichier .rom de JTFRAME (en-tete de 32 octets puis les ROM du jeu) est envoye tel
// quel a partir de l'adresse 0 ; rtl/s16_system.sv le range en SDRAM (comme le HPS de MiSTer).
typedef struct { uint32_t done, total, last_pct; } load_ctx;

static void progress(uint32_t done, uint32_t total)
{
    int w = COLS - 2;
    int n = (int)(done / (total / w + 1));
    for (int c = 0; c < w; c++) put(ROW_STAT - 1, 1 + c, c < n ? 0x88 : 0x80 + 1, c < n ? C_YELLOW : C_GRAY);
}

static int sink(const uint8_t *d, uint32_t n, void *v)
{
    load_ctx *x = v;
    for (uint32_t i = 0; i < n; i++) DN_DATA = d[i];
    x->done += n;
    uint32_t pct = x->done / (x->total / 100 + 1);   // pas de division 64 bits
    if (pct != x->last_pct) { x->last_pct = pct; progress(x->done, x->total); }
    return 0;
}

// ------------------------------------------------------------------ DIP du jeu
// Fichier texte <jeu>.dsw (tools/make_roms.ps1, d'apres le .mra), une information par ligne :
//   core=16A | 16B           systeme du jeu (verifie avec le registre CORE_ID)
//   name=<nom du jeu>
//   default=fdff             valeur des DIP au demarrage (hexadecimal, 32 bits)
//   <nom>|<bit>[,<bit fin>]|<valeur 0>,<valeur 1>,...   un reglage (comme dans le .mra)
#define DSW_MAX  1536
#define MAX_DIPS 24
typedef struct { const char *name, *ids; uint8_t lo, hi, n; } dip_t;
static char dsw_buf[DSW_MAX + 1];
static dip_t dips[MAX_DIPS];
static int n_dips;
static uint32_t dsw_core, dip_default, dip_value;
static const char *dsw_title;

static fat_entry dsw_file;
static char dsw_name[NAME_MAX_LEN + 1];
static int find_dsw(const fat_entry *e, void *ctx)
{
    (void)ctx;
    if (!e->is_dir && same_name(e->name, dsw_name)) dsw_file = *e;
    return 0;
}

static uint32_t hexval(const char *s)
{
    uint32_t v = 0;
    for (;; s++) {
        char c = low(*s);
        if (c >= '0' && c <= '9') v = v << 4 | (uint32_t)(c - '0');
        else if (c >= 'a' && c <= 'f') v = v << 4 | (uint32_t)(c - 'a' + 10);
        else return v;
    }
}
static int decval(const char **s)
{
    int v = 0;
    while (**s >= '0' && **s <= '9') v = v * 10 + (*(*s)++ - '0');
    return v;
}
static int starts(const char *s, const char *p) { while (*p) if (*s++ != *p++) return 0; return 1; }

// lit <base>.dsw dans le dossier courant ; sans fichier : pas de DIP, tout a 1
static void read_dsw(const fat_entry *rom)
{
    n_dips = 0; dsw_core = 0; dip_default = 0xFFFFFFFFu; dsw_title = 0;
    int n = 0;
    while (rom->name[n]) n++;
    n -= 4;                                          // sans ".rom"
    for (int i = 0; i < n; i++) dsw_name[i] = rom->name[i];
    cat_str(dsw_name, n, DSW_EXT);
    dsw_file.name[0] = 0;
    fat_list(cur_dir, find_dsw, 0);
    if (!dsw_file.name[0]) return;
    uint32_t len = dsw_file.size < DSW_MAX ? dsw_file.size : DSW_MAX;
    if (fat_read_at(&dsw_file, 0, (uint8_t *)dsw_buf, len) != FAT_OK) return;
    dsw_buf[len] = 0;
    char *p = dsw_buf;
    while (*p) {
        char *line = p;
        while (*p && *p != '\n') p++;
        if (*p) *p++ = 0;
        for (char *q = line; *q; q++) if (*q == '\r') *q = 0;
        if (starts(line, "core=")) dsw_core = hexval(line + 5);
        else if (starts(line, "name=")) dsw_title = line + 5;
        else if (starts(line, "default=")) dip_default = hexval(line + 8);
        else if (n_dips < MAX_DIPS) {
            char *b = line, *ids;
            while (*b && *b != '|') b++;
            if (!*b) continue;
            *b++ = 0;
            const char *s = b;
            int lo = decval(&s), hi = lo;
            if (*s == ',') { s++; hi = decval(&s); }
            if (*s != '|' || hi < lo || hi > 31 || hi - lo > 7) continue;
            ids = (char *)s + 1;
            int cnt = 1;
            for (const char *q = ids; *q; q++) if (*q == ',') cnt++;
            dip_t *d = &dips[n_dips++];
            d->name = line; d->ids = ids; d->lo = (uint8_t)lo; d->hi = (uint8_t)hi;
            d->n = (uint8_t)(cnt > 255 ? 255 : cnt);
        }
    }
}

static uint32_t dip_get(const dip_t *d)
{
    return (dip_value >> d->lo) & ((2u << (d->hi - d->lo)) - 1);
}

// k-ieme valeur de la liste (separee par des virgules) copiee dans out
static void dip_id(const dip_t *d, uint32_t k, char *out, int max)
{
    const char *s = d->ids;
    while (k && *s) if (*s++ == ',') k--;
    int i = 0;
    if (!*s && k) { out[0] = '?'; out[1] = 0; return; }
    while (*s && *s != ',' && i < max - 1) out[i++] = *s++;
    out[i] = 0;
}

static const char *load_err;
static int load_rom(const fat_entry *e)
{
    if (e->size < 64u * 1024u || e->size > ROM_MAX_SIZE) {
        load_err = "Taille de fichier .rom incorrecte";
        return -1;
    }
    read_dsw(e);
    uint32_t id = CORE_ID & 0xFFF;
    if (dsw_core && dsw_core != id) {
        load_err = dsw_core == 0x16B ? "Jeu System 16B : prendre FPGA_S16B"
                                     : "Jeu System 16A : prendre FPGA_S16A";
        return -1;
    }
    SYS_CTRL = SYS_CORE_RESET | SYS_OSD_VISIBLE;
    dip_value = dip_default;
    CORE_DIP = dip_value;
    fill_row(ROW_STAT, C_WHITE);
    int c = say(ROW_STAT, 1, "Chargement : ", C_WHITE);
    print(ROW_STAT, c, dsw_title ? dsw_title : e->name, C_YELLOW, 0);

    DN_ADDR = 0;
    load_ctx x = {0, e->size, 101};
    if (fat_read(e, sink, &x)) {
        game_loaded = 0;
        load_err = "Erreur de lecture de la carte SD";
        return -1;
    }
    game_loaded = 1;
    SYS_CTRL = 0;                    // coeur demarre, menu cache
    return 0;
}

// ------------------------------------------------------------------ entrees
static uint32_t btn_prev, rep_mask, rep_time;
static uint32_t key_t0;
static int key_down, key_long_done;
#define K_NEXT 0x10000u               // evenements du bouton KEY1
#define K_OK   0x20000u

// rend les boutons nouvellement appuyes (avec repetition auto sur haut/bas/gauche/droite)
static uint32_t poll(void)
{
    uint32_t now = millis();
    uint32_t b = INPUT;
    uint32_t ev = b & ~btn_prev;
    uint32_t dirs = b & (BTN_UP | BTN_DOWN | BTN_LEFT | BTN_RIGHT);
    if (ev & dirs) { rep_mask = dirs; rep_time = now + 400; }
    else if (dirs && dirs == rep_mask && (int32_t)(now - rep_time) >= 0) { ev |= dirs; rep_time = now + 70; }
    if (!dirs) rep_mask = 0;
    btn_prev = b;

    // KEY1 : anti-rebond de 20 ms, court = suivant, long = ouvrir
    static uint32_t key_stable_t; static int key_raw;
    int k = (b & BTN_KEY1) != 0;
    if (k != key_raw) { key_raw = k; key_stable_t = now; }
    if ((now - key_stable_t) >= 20 && k != key_down) {
        key_down = k;
        if (k) { key_t0 = now; key_long_done = 0; }
        else if (!key_long_done) ev |= K_NEXT;
    }
    if (key_down && !key_long_done && now - key_t0 >= 1000) { key_long_done = 1; ev |= K_OK; }
    return ev;
}


// ------------------------------------------------------------------ options video
// Effets d'ecran et mires de reglage repris de PuceArcade JammaGui, transmis au
// materiel par CORE_CFG (detail des bits dans rtl/s16_video.sv).
// Reglages gardes jusqu'a l'extinction de la carte.
static const char *const scan_names[] = {"Non", "Standard", "Adaptatives", "Faisceau gaussien"};
static const char *const mask_names[] = {"Aucun", "Sony Trinitron", "Fentes (arcade)"};
static const char *const col_names[]  = {"Neutre", "Gamma 1,10", "9300 K, gamma 1,10"};
static const char *const preset_names[] = {"Aucun", "Arcade 15 kHz", "Sony Trinitron",
                                           "Personnalisé"};

static const char *const v_geo[]  = {"Blanc sur noir", "Gris sur noir"};
static const char *const v_conv[] = {"Points", "Croix", "Grille fine"};
static const char *const v_bars[] = {"75 %", "100 %"};
static const char *const v_pur[]  = {"Rouge", "Vert", "Bleu", "Blanc", "Gris 50 %", "Noir"};
static const char *const v_ramp[] = {"Continus", "16 paliers"};
static const char *const v_mov[]  = {"Lent", "Rapide"};
static const char *const v_std[]  = {"Standard"};

typedef struct { const char *name; const char *help; const char *const *var; int nvar; } mire_t;
static const mire_t mires[] = {
    {"Géométrie", "Les cases doivent être carrées et de même taille, les cercles ronds, "
                  "les lignes droites. Règle le format d'image et la géométrie de l'écran.", v_geo, 2},
    {"Convergence", "Points et lignes blancs, sans franges rouges ou bleues. Vérifie la "
                    "convergence et la netteté de l'écran.", v_conv, 3},
    {"Overscan", "Chaque cadre indique la part coupée (0 à 10 %). Le cadre visible le plus "
                 "extérieur donne l'overscan de l'écran ; un vrai moniteur cachait 3 à 6 %.", v_std, 1},
    {"Barres de couleur", "Blanc, jaune, cyan, vert, magenta, rouge, bleu : couleurs franches "
                          "et lumineuses. Règle la couleur et la teinte de l'écran.", v_bars, 2},
    {"Pureté (plein écran)", "Un aplat doit être uniforme sur tout l'écran. Vérifie les "
                             "taches, le vignettage et les scanlines.", v_pur, 6},
    {"Contraste", "Les onze paliers du haut doivent tous se distinguer, et les six blancs du "
                  "bas (90 à 100 %) ne doivent pas se confondre. Règle le contraste.", v_std, 1},
    {"Luminosité (noirs)", "Sur le noir, la barre à 2 % doit être à peine visible et celle "
                           "à 5 % nette. Règle la luminosité de l'écran.", v_std, 1},
    {"Dégradés RVB", "Dégradés sans cassure ni dominante. Règle la température des couleurs "
                     "et le gamma de l'écran.", v_ramp, 2},
    {"Gamma", "Recule-toi : le carré dont la teinte se fond dans la trame noir et blanc "
              "indique le gamma de la chaîne (1.8, 2.2 ou 2.5). À regarder sans scanlines.", v_std, 1},
    {"Netteté", "Rayures de 1 à 4 pixels : vérifie la netteté et l'agrandissement de l'écran "
                "(moiré, flou).", v_std, 1},
    {"Mouvement", "Barre et carré en mouvement : vérifie la rémanence et le flou de l'écran.",
                  v_mov, 2},
};
#define N_MIRES ((int)(sizeof(mires) / sizeof(mires[0])))

// v[] : reglages ; profondeur en pas de 5 %, pixels sombres / clairs et force en pas de 10 %
enum { V_SCAN, V_DEPTH, V_DK, V_BR, V_MASK, V_FORCE, V_COL, V_N };
static int v[V_N] = {0, 10, 4, 8, 0, 10, 0};
static int mire_id, mire_var;

static void set_cfg(int show)
{
    CORE_CFG = (uint32_t)v[V_SCAN] | (show ? 8u : 0u) | (uint32_t)mire_id << 4 | (uint32_t)mire_var << 8
             | (uint32_t)v[V_DEPTH] << 11 | (uint32_t)v[V_DK] << 16 | (uint32_t)v[V_BR] << 20
             | (uint32_t)v[V_MASK] << 24 | (uint32_t)v[V_FORCE] << 26 | (uint32_t)v[V_COL] << 30;
}

// prereglages du GUI : scanlines, sombres, clairs, masque, force, couleur (-1 = sans importance)
static const signed char presets[3][6] = {
    {0, -1, -1, 0, -1, 0},           // aucun
    {3, -1, -1, 2, 7, 2},            // moniteur d'arcade 15 kHz : faisceau, fentes 70 %, 9300 K
    {2, 4, 8, 1, 10, 1},             // Sony Trinitron : adaptatives 40/80, grille, gamma 1,10
};
static const unsigned char preset_v[6] = {V_SCAN, V_DK, V_BR, V_MASK, V_FORCE, V_COL};
static int preset_of(void)
{
    for (int p = 0; p < 3; p++) {
        int ok = 1;
        for (int i = 0; i < 6; i++)
            if (presets[p][i] >= 0 && v[preset_v[i]] != presets[p][i]
                && !(i < 3 && i > 0 && v[V_SCAN] != 2)          // sombres / clairs : adaptatives seulement
                && !(i == 4 && v[V_MASK] == 0)) ok = 0;
        if (ok) return p;
    }
    return 3;
}

// texte UTF-8 coupe aux espaces (pas aux espaces insecables) sur les lignes r0..r1, colonnes 1..COLS-2
static void wrap(int r0, int r1, const char *s, uint32_t attr)
{
    const uint8_t *p = (const uint8_t *)s;
    int r = r0, c = 1;
    while (*p && r <= r1) {
        while (*p == ' ') p++;
        int w = 0, n = 0;                      // largeur affichee et octets du mot
        while (p[n] && p[n] != ' ') { if ((p[n] & 0xC0) != 0x80) w++; n++; }
        if (c > 1 && c + 1 + w > COLS - 1) { r++; c = 1; if (r > r1) break; }
        if (c > 1) c++;
        char word[48];
        if (n > 47) n = 47;
        for (int i = 0; i < n; i++) word[i] = (char)p[i];
        word[n] = 0;
        c = say(r, c, word, attr);
        p += n;
    }
}

// lignes de la page : prereglage, reglages, mire
enum { I_PRESET, I_SCAN, I_DEPTH, I_DK, I_BR, I_MASK, I_FORCE, I_COL, I_MIRE, I_VAR, I_SHOW };
static int items[12], n_items;
static void build_items(void)
{
    n_items = 0;
    items[n_items++] = I_PRESET;
    items[n_items++] = I_SCAN;
    if (v[V_SCAN] == 1) items[n_items++] = I_DEPTH;
    if (v[V_SCAN] == 2) { items[n_items++] = I_DK; items[n_items++] = I_BR; }
    items[n_items++] = I_MASK;
    if (v[V_MASK]) items[n_items++] = I_FORCE;
    items[n_items++] = I_COL;
    items[n_items++] = I_MIRE;
    items[n_items++] = I_VAR;
    items[n_items++] = I_SHOW;
}

static void draw_options(int cur)
{
    static const char *const label[] = {"Préréglage", "Scanlines", "  Profondeur", "  Pix. sombres",
                                        "  Pix. clairs", "Masque", "  Force", "Couleur", "Mire",
                                        "  Variante", "Voir la mire"};
    cls();
    fill_row(0, C_CYAN | INV);
    say(0, 1, "FPGA " CORE_NAME " - options vidéo", C_CYAN | INV);
    for (int c = 0; c < COLS; c++) { put(1, c, 0x80 + 1, C_GRAY); put(ROW_HELP1 - 1, c, 0x80 + 1, C_GRAY); }
    const mire_t *m = &mires[mire_id];
    for (int i = 0; i < n_items; i++) {
        int it = items[i], r = 2 + i, pct = -1;
        const char *val = 0;
        switch (it) {
        case I_PRESET: val = preset_names[preset_of()]; break;
        case I_SCAN:   val = scan_names[v[V_SCAN]]; break;
        case I_DEPTH:  pct = v[V_DEPTH] * 5; break;
        case I_DK:     pct = v[V_DK] * 10; break;
        case I_BR:     pct = v[V_BR] * 10; break;
        case I_MASK:   val = mask_names[v[V_MASK]]; break;
        case I_FORCE:  pct = v[V_FORCE] * 10; break;
        case I_COL:    val = col_names[v[V_COL]]; break;
        case I_MIRE:   val = m->name; break;
        case I_VAR:    val = m->var[mire_var]; break;
        }
        char b[8];
        if (pct >= 0) { int k = cat_num(b, 0, (uint32_t)pct); cat_str(b, k, " %"); val = b; }
        uint32_t a = (i == cur) ? (C_YELLOW | INV) : (it >= I_MIRE ? C_CYAN : C_WHITE);
        fill_row(r, a);
        say(r, 1, label[it], a);
        if (val) {
            int c = say(r, 16, "< ", a);
            c = say(r, c, val, a);
            say(r, c, " >", a);
        }
    }
    wrap(14, 19, m->help, C_WHITE);
    say(21, 1, "Mire affichée : gauche/droite = mire,", C_GRAY);
    say(22, 1, "haut/bas = variante, rond = retour.", C_GRAY);
    say(ROW_HELP1, 1, "Haut/Bas: choix  Gauche/Droite: valeur", C_GRAY);
    say(ROW_HELP2, 1, game_loaded ? "Croix: voir la mire  Rond: retour L2: jeu"
                                  : "Croix: voir la mire  Rond: retour", C_GRAY);
    say(ROW_STAT, 1, "Réglages gardés jusqu'à l'extinction", C_GRAY);
}

static int wrapi(int x, int d, int n) { x += d; return x < 0 ? n - 1 : x >= n ? 0 : x; }
static int clampi(int x, int lo, int hi) { return x < lo ? lo : x > hi ? hi : x; }

// mire en plein ecran (menu cache, jeu en pause) jusqu'a rond, croix, START, L2/R2 ou KEY1 long
static void show_mire(void)
{
    uint32_t ctrl = SYS_CTRL;
    set_cfg(1);
    SYS_CTRL = ctrl & ~SYS_OSD_VISIBLE;
    for (;;) {
        uint32_t ev = poll();
        if (ev & (BTN_CIRCLE | BTN_CROSS | BTN_START | BTN_L1 | K_OK)) break;
        int d = (ev & (BTN_RIGHT | K_NEXT)) ? 1 : (ev & BTN_LEFT) ? -1 : 0;
        if (d) { mire_id = wrapi(mire_id, d, N_MIRES); mire_var = 0; set_cfg(1); }
        d = (ev & BTN_DOWN) ? 1 : (ev & BTN_UP) ? -1 : 0;
        if (d) { mire_var = wrapi(mire_var, d, mires[mire_id].nvar); set_cfg(1); }
    }
    set_cfg(0);
    SYS_CTRL = ctrl;
}

// page des options ; rend 1 pour revenir au jeu (L2/R2), 0 pour revenir a la liste
static int options_menu(void)
{
    static int cur;
    build_items();
    if (cur >= n_items) cur = n_items - 1;
    draw_options(cur);
    for (;;) {
        uint32_t ev = poll();
        if ((ev & BTN_L1) && game_loaded) return 1;
        if (ev & (BTN_CIRCLE | BTN_SELECT)) return 0;
        int redraw = 0;
        if (ev & BTN_UP)   { cur = wrapi(cur, -1, n_items); redraw = 1; }
        if (ev & BTN_DOWN) { cur = wrapi(cur, 1, n_items); redraw = 1; }
        int d = (ev & BTN_RIGHT) ? 1 : (ev & BTN_LEFT) ? -1 : 0, it = items[cur];
        if (d) {
            switch (it) {
            case I_PRESET: {
                int p = preset_of();
                p = p == 3 ? (d > 0 ? 0 : 2) : wrapi(p, d, 3);
                for (int i = 0; i < 6; i++) if (presets[p][i] >= 0) v[preset_v[i]] = presets[p][i];
                break;
            }
            case I_SCAN:  v[V_SCAN] = wrapi(v[V_SCAN], d, 4); break;
            case I_DEPTH: v[V_DEPTH] = clampi(v[V_DEPTH] + d, 0, 19); break;
            case I_DK:    v[V_DK] = clampi(v[V_DK] + d, 0, 10); if (v[V_BR] < v[V_DK]) v[V_BR] = v[V_DK]; break;
            case I_BR:    v[V_BR] = clampi(v[V_BR] + d, v[V_DK], 10); break;
            case I_MASK:  v[V_MASK] = wrapi(v[V_MASK], d, 3); break;
            case I_FORCE: v[V_FORCE] = clampi(v[V_FORCE] + d, 0, 10); break;
            case I_COL:   v[V_COL] = wrapi(v[V_COL], d, 3); break;
            case I_MIRE:  mire_id = wrapi(mire_id, d, N_MIRES); mire_var = 0; break;
            case I_VAR:   mire_var = wrapi(mire_var, d, mires[mire_id].nvar); break;
            }
            set_cfg(0);
            int n = n_items;
            build_items();
            if (n_items != n && cur >= n_items) cur = n_items - 1;
            redraw = 1;
        }
        if ((ev & (BTN_CROSS | BTN_START)) && it >= I_MIRE) { show_mire(); redraw = 1; }
        if (redraw) draw_options(cur);
    }
}

// ------------------------------------------------------------------ page des DIP
// Reglages du jeu charge (fichier .dsw) ; chaque changement part tout de suite vers le
// coeur, mais beaucoup de jeux ne lisent leurs DIP qu'au demarrage : derniere ligne =
// redemarrer le jeu. Rend 1 pour revenir au jeu (L2/R2), 0 pour revenir a la liste.
static void draw_dips(int cur)
{
    cls();
    fill_row(0, C_CYAN | INV);
    say(0, 1, "FPGA " CORE_NAME " - DIP du jeu", C_CYAN | INV);
    print(1, 1, dsw_title ? dsw_title : "", C_YELLOW, 0);
    for (int c = 0; c < COLS; c++) { put(2, c, 0x80 + 1, C_GRAY); put(ROW_HELP1 - 1, c, 0x80 + 1, C_GRAY); }
    for (int i = 0; i <= n_dips; i++) {
        int r = 3 + i;
        uint32_t a = (i == cur) ? (C_YELLOW | INV) : (i == n_dips ? C_CYAN : C_WHITE);
        fill_row(r, a);
        if (i == n_dips) { say(r, 1, "Redémarrer le jeu", a); break; }
        char val[COLS];
        dip_id(&dips[i], dip_get(&dips[i]), val, 20);
        int c = print(r, 1, dips[i].name, a, 0);
        if (c > 18) c = 18;
        c = say(r, c + 1, "< ", a);
        c = print(r, c, val, a, 0);
        say(r, c, " >", a);
    }
    if (!n_dips) center(ROW_HELP1 - 3, "(pas de fichier .dsw pour ce jeu)", C_GRAY);
    say(ROW_HELP1, 1, "Haut/Bas: choix  Gauche/Droite: valeur", C_GRAY);
    say(ROW_HELP2, 1, "Croix: redémarrer  Rond: retour L2: jeu", C_GRAY);
    say(ROW_STAT, 1, "Gardés jusqu'au prochain chargement", C_GRAY);
}

static int dip_menu(void)
{
    static int cur;
    if (cur > n_dips) cur = 0;
    draw_dips(cur);
    for (;;) {
        uint32_t ev = poll();
        if (ev & BTN_L1) return 1;
        if (ev & (BTN_CIRCLE | BTN_TRIANGLE)) return 0;
        int redraw = 0;
        if (ev & BTN_UP)   { cur = wrapi(cur, -1, n_dips + 1); redraw = 1; }
        if (ev & BTN_DOWN) { cur = wrapi(cur, 1, n_dips + 1); redraw = 1; }
        int d = (ev & BTN_RIGHT) ? 1 : (ev & BTN_LEFT) ? -1 : 0;
        if (d && cur < n_dips) {
            dip_t *p = &dips[cur];
            uint32_t mask = (2u << (p->hi - p->lo)) - 1;
            uint32_t n = p->n < mask + 1 ? p->n : mask + 1;
            uint32_t v = dip_get(p);
            v = v >= n ? 0 : (uint32_t)wrapi((int)v, d, (int)n);
            dip_value = (dip_value & ~(mask << p->lo)) | v << p->lo;
            CORE_DIP = dip_value;
            redraw = 1;
        }
        if ((ev & (BTN_CROSS | BTN_START)) && cur == n_dips) {
            SYS_CTRL = SYS_CORE_RESET | SYS_OSD_VISIBLE;   // jeu tenu en reset un instant
            delay_ms(50);
            return 1;
        }
        if (redraw) draw_dips(cur);
    }
}

// ------------------------------------------------------------------ carte
static int mount_and_open(int first)
{
    int r = sd_init();
    if (r == SD_NO_CARD) return -1;
    if (r != SD_OK) return -2;
    r = fat_mount();
    if (r == FAT_EXFAT) return -3;
    if (r != FAT_OK) return -4;
    depth = 0;
    path[0] = '/'; path[1] = 0;
    sel = top = 0;
    if (load_dir(0)) return -4;
    for (int i = 0; i < n_entries; i++)
        if (E(i).is_dir && same_name(E(i).name, START_DIR)) {
            depth++;
            path_push(E(i).name);
            if (load_dir(E(i).cluster)) return -4;
            break;
        }
    if (first)
        for (int i = 0; i < n_entries; i++)
            if (!E(i).is_dir && same_name(E(i).name, BOOT_FILE)) { sel = i; return 1; }
    return 0;
}

// attend une carte lisible ; rend 1 si l'utilisateur prefere revenir au jeu (L1)
static int wait_for_card(int can_exit)
{
    static const char *msg[] = {"Insérez une carte SD", "Carte SD illisible",
                                "Carte en exFAT : formatez-la en FAT32", "Pas de partition FAT16/FAT32"};
    for (;;) {
        int r = mount_and_open(0);
        if (r >= 0) return 0;
        draw_frame();
        center(12, msg[-r - 1], C_YELLOW);
        center(14, "(nouvel essai chaque seconde)", C_GRAY);
        uint32_t t = millis();
        while (millis() - t < 1000)
            if ((poll() & BTN_L1) && can_exit) return 1;
    }
}

// ------------------------------------------------------------------ programme principal
int main(void)
{
    cyc_per_ms = CLK_HZ / 1000;
    ms_last_cyc = cycles();
    SYS_CTRL = SYS_CORE_RESET;       // coeur arrete, ecran pas encore efface
    cls();
    SYS_CTRL = SYS_CORE_RESET | SYS_OSD_VISIBLE;
    LEDS = 1;

    int menu = 1;
    int r = mount_and_open(1);
    if (r == 1 && load_rom(&E(sel)) == 0) menu = 0;     // boot.rom
    else if (r < 0) wait_for_card(0);
    if (menu) { draw_frame(); draw_list(); show_count(); }

    for (;;) {
        uint32_t ev = poll();
        LEDS = (millis() >> (menu ? 8 : 9)) & 1;

        if (!menu) {                                           // jeu en cours
            if (ev & BTN_L1) {
                SYS_CTRL = SYS_CORE_PAUSE | SYS_OSD_VISIBLE;
                menu = 1;
                draw_frame();
                status("Lecture de la carte...", C_GRAY);
                // on relit la carte : elle a pu etre changee
                char saved[80];
                memcpy(saved, path, sizeof(saved));
                int s = sel, d = depth;
                uint32_t dir = cur_dir, serial = fat_serial;
                if (mount_and_open(0) < 0 && wait_for_card(game_loaded)) {
                    SYS_CTRL = 0;                              // pas de carte : retour au jeu
                    menu = 0;
                    continue;
                }
                // meme carte : on revient dans le dossier ou l'on etait
                if (fat_serial == serial && dir != cur_dir && load_dir(dir) == 0) {
                    memcpy(path, saved, sizeof(path));
                    depth = d;
                }
                if (same_name(saved, path)) sel = s < n_entries ? s : 0;
                draw_frame(); draw_list(); show_count();
            }
            continue;
        }

        if ((ev & BTN_L1) && game_loaded) {                   // retour au jeu
            SYS_CTRL = 0;
            menu = 0;
            continue;
        }
        if ((ev & BTN_TRIANGLE) && game_loaded) {             // DIP du jeu
            if (dip_menu()) { SYS_CTRL = 0; menu = 0; continue; }
            draw_frame(); draw_list(); show_count();
            continue;
        }
        if (ev & BTN_SELECT) {                                // options video
            if (options_menu()) { SYS_CTRL = 0; menu = 0; continue; }
            draw_frame(); draw_list(); show_count();
            continue;
        }
        int moved = 0;
        if (n_entries) {
            if (ev & BTN_UP)    { sel = sel > 0 ? sel - 1 : n_entries - 1; moved = 1; }
            if (ev & BTN_DOWN)  { sel = sel < n_entries - 1 ? sel + 1 : 0; moved = 1; }
            if (ev & K_NEXT)    { sel = sel < n_entries - 1 ? sel + 1 : 0; moved = 1; }
            if (ev & BTN_LEFT)  { sel = sel > LIST_ROWS ? sel - LIST_ROWS : 0; moved = 1; }
            if (ev & BTN_RIGHT) { sel = sel + LIST_ROWS < n_entries ? sel + LIST_ROWS : n_entries - 1; moved = 1; }
        }
        int open = (ev & (BTN_CROSS | BTN_START | K_OK)) && n_entries;
        int back = (ev & BTN_CIRCLE) && depth > 0;
        if (open && E(sel).is_dir) {
            fat_entry e = E(sel);
            if (e.name[0] == '.') back = 1;
            else {
                depth++;
                path_push(e.name);
                if (load_dir(e.cluster)) { status("Erreur de lecture du dossier", C_YELLOW); }
                sel = top = 0;
                draw_list(); show_count();
                continue;
            }
            open = 0;
        }
        if (back) {
            // le dossier parent est donne par l'entree ".." du dossier courant
            uint32_t parent = 0;
            for (int i = 0; i < n_entries; i++)
                if (E(i).is_dir && E(i).name[0] == '.') parent = E(i).cluster;
            char child[NAME_MAX_LEN + 1];
            int n = 0, p = 0;
            while (path[n]) n++;
            p = n; while (p > 0 && path[p - 1] != '/') p--;
            for (int i = 0; p + i <= n; i++) child[i] = path[p + i];
            depth--;
            path_pop();
            if (load_dir(parent)) status("Erreur de lecture du dossier", C_YELLOW);
            sel = top = 0;
            for (int i = 0; i < n_entries; i++) if (same_name(E(i).name, child)) sel = i;
            draw_list(); show_count();
            continue;
        }
        if (open) {
            if (load_rom(&E(sel)) == 0) { menu = 0; continue; }
            draw_frame(); draw_list();
            status(load_err, C_YELLOW);
            continue;
        }
        if (moved) draw_list();
    }
}
