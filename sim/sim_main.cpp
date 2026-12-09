// Banc de test Verilator du System 16 (rtl/s16_system.sv, via sim/sim_s16.sv).
//
//   ./obj_dir/Vsim_s16 jeu.rom [options]
//     --frames N        nombre d'images à simuler après le chargement (défaut 600)
//     --ppm F1,F2,...   écrit out/frame_F.ppm (image 320x224 active) pour ces images
//     --ppm-every N     écrit aussi une image toutes les N images
//     --dip HEX         DIP du jeu (contenu du fichier .dip de jtframe, ex. fcff)
//     --press B@F1-F2   appuie sur B (right,left,down,up,b1,b2,b3,b4,start,coin,start2,coin2)
//                       de l'image F1 à F2 ; option répétable
//     --wav fichier     enregistre le son (stéréo 16 bits, cadence « sample » du cœur)
//
// La ROM (.rom de JTFRAME, en-tête de 32 octets compris) est envoyée octet par octet
// sur le bus ioctl, comme le fera le menu. Le modèle de SDRAM est celui de JTFRAME.
#include "Vsim_s16.h"
#include "verilated.h"
#include "sdram.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <algorithm>
#include <map>
#include <set>
#include <string>
#include <vector>
#include <sys/stat.h>

static Vsim_s16* top;
static SDRAMModel* sdr;
static uint64_t ticks = 0;          // périodes de clk48
static uint64_t simtime_ps = 0;
static const uint64_t HALF_PS = 9930; // clk48 = 50,35 MHz

static uint64_t n_rd[4], n_wr[4];     // commandes SDRAM par banque (diagnostic)
static int sdr_trace = 0;             // 1 : trace du bus SDRAM à la première lecture banque 0
static void sdram_negedge() {
    SDRAMPins p;
    p.cke  = top->SDRAM_CKE;
    p.ncs  = top->SDRAM_nCS;
    p.nras = top->SDRAM_nRAS;
    p.ncas = top->SDRAM_nCAS;
    p.nwe  = top->SDRAM_nWE;
    p.ba   = top->SDRAM_BA & 3;
    p.dqm  = (top->SDRAM_DQMH << 1) | top->SDRAM_DQML;
    p.a    = top->SDRAM_A;
    p.din  = top->sdr_dq_out;
    if (!p.ncs && p.nras && !p.ncas) { if (p.nwe) n_rd[p.ba]++; else n_wr[p.ba]++; }
    if (!p.ncs && !p.nras && !p.ncas && !p.nwe && getenv("S16_DIAG")) printf("SDRAM LOAD_MODE a=%04x période %llu\n", p.a, (unsigned long long)ticks);
    if (ticks < 20000 && !p.ncs && !(p.nras && p.ncas && p.nwe) && getenv("S16_DIAG"))
        printf("SDRAM init période %llu cmd=%d%d%d a=%04x cke=%d\n", (unsigned long long)ticks, p.nras, p.ncas, p.nwe, p.a, p.cke);
    SDRAMOutputs o = sdr->tick(p, simtime_ps);
    if (sdr_trace > 0) {   // trace du bus SDRAM après la première lecture en banque 0 (diagnostic)
        static int left = -1;
        if (left < 0 && !p.ncs && p.nras && !p.ncas && p.nwe && p.ba == 0) left = 40;
        if (left > 0) {
            left--;
            printf("sdr cmd=%d%d%d%d ba=%d a=%04x dqm=%d drv=%d dq=%04x\n", p.ncs, p.nras, p.ncas, p.nwe, p.ba, p.a, p.dqm, o.dq_drive, o.dq);
            if (!left) sdr_trace = 0;
        }
    }
    top->sdr_dq_drv = o.dq_drive;
    if (o.dq_drive) top->sdr_dq_in = o.dq;
}

// Une période de clk48 ; clk24 change à chaque front montant de clk48
static void tick() {
    top->clk48 = 1;
    if (ticks & 1) top->clk24 = 0; else top->clk24 = 1;
    top->eval();
    simtime_ps += HALF_PS;
    top->clk48 = 0;
    top->eval();
    sdram_negedge();
    top->eval();
    simtime_ps += HALF_PS;
    if (getenv("S16_DIAG")) {   // transitions rst/init du contrôleur SDRAM
        static int last = -1;
        if (top->dbg_sdr != last) { printf("SDRAM ctrl période %llu : rst=%d init=%d\n", (unsigned long long)ticks, top->dbg_sdr >> 1, top->dbg_sdr & 1); last = top->dbg_sdr; }
    }
    ticks++;
}

struct Press { int bit, f1, f2; };
static int btn_bit(const char* s) {
    const char* n[] = {"right","left","down","up","b1","b2","b3","b4","b5","start","coin","start2","coin2"};
    for (int i = 0; i < 13; i++) if (!strcmp(s, n[i])) return i;
    fprintf(stderr, "bouton inconnu : %s\n", s); exit(2);
}

static void write_ppm(const std::vector<uint32_t>& img, int w, int h, int frame) {
    char name[64]; snprintf(name, sizeof name, "out/frame_%04d.ppm", frame);
    FILE* f = fopen(name, "wb");
    if (!f) { perror(name); return; }
    fprintf(f, "P6\n%d %d\n255\n", w, h);
    for (int i = 0; i < w * h; i++) {
        uint32_t p = img[i];
        fputc((p >> 16) & 255, f); fputc((p >> 8) & 255, f); fputc(p & 255, f);
    }
    fclose(f);
    printf("image %d -> %s\n", frame, name);
}

static void wav_header(FILE* f, uint32_t rate, uint32_t nbytes) {
    auto w32 = [&](uint32_t v) { fwrite(&v, 4, 1, f); };
    auto w16 = [&](uint16_t v) { fwrite(&v, 2, 1, f); };
    fwrite("RIFF", 1, 4, f); w32(36 + nbytes); fwrite("WAVEfmt ", 1, 8, f);
    w32(16); w16(1); w16(2); w32(rate); w32(rate * 4); w16(4); w16(16);
    fwrite("data", 1, 4, f); w32(nbytes);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 2) { fprintf(stderr, "usage : %s jeu.rom|--menu +img=carte.img [options]\n", argv[0]); return 2; }
    // --menu (banc construit par sim/build.sh <cœur> menu) : le jeu vient de la carte SD
    // simulée, chargé par le menu PicoRV32 ; DIP lus dans le fichier .dsw par le menu.
    const bool menu_mode = !strcmp(argv[1], "--menu");
    int max_frames = 600, ppm_every = 0; uint32_t dip = 0xffffffff;
    const char* wav_path = nullptr;
    std::set<int> ppm; std::vector<Press> presses;
    for (int i = 2; i < argc; i++) {
        if (!strcmp(argv[i], "--frames") && i+1 < argc) max_frames = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--ppm-every") && i+1 < argc) ppm_every = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--dip") && i+1 < argc) dip = strtoul(argv[++i], nullptr, 16);
        else if (!strcmp(argv[i], "--wav") && i+1 < argc) wav_path = argv[++i];
        else if (!strcmp(argv[i], "--ppm") && i+1 < argc) {
            char* s = strdup(argv[++i]);
            for (char* t = strtok(s, ","); t; t = strtok(nullptr, ",")) ppm.insert(atoi(t));
        } else if (!strcmp(argv[i], "--press") && i+1 < argc) {
            char name[16]; int f1, f2;
            if (sscanf(argv[++i], "%15[a-z0-9]@%d-%d", name, &f1, &f2) != 3) { fprintf(stderr, "--press B@F1-F2\n"); return 2; }
            presses.push_back({btn_bit(name), f1, f2});
        } else if (argv[i][0] == '+') continue;                // +img=... (lu par le banc)
        else { fprintf(stderr, "option inconnue : %s\n", argv[i]); return 2; }
    }

    std::vector<uint8_t> rom;
    if (!menu_mode) {
        FILE* f = fopen(argv[1], "rb");
        if (!f) { perror(argv[1]); return 2; }
        int c;
        while ((c = fgetc(f)) != EOF) rom.push_back((uint8_t)c);
        fclose(f);
        printf("ROM %s : %zu octets, DIP %08x\n", argv[1], rom.size(), dip);
    }
    // Diagnostic : contenu de chaque banque SDRAM comparé au fichier .rom
    auto compare_banks = [&]() {
        const uint32_t st[5] = { 0, 0x40000, 0x88000, 0x100000, 0x180000 };   // plan 16A (macros.def)
        for (int b = 0; b < 4; b++) {
            long bad = 0, n = 0; int firstbad = -1;
            for (uint32_t o = st[b]; o + 1 < st[b+1] && 32 + o + 1 < rom.size(); o += 2, n++) {
                uint16_t want = rom[32+o] | (rom[33+o] << 8);
                uint16_t got  = sdr->read_word(b, (o - st[b]) >> 1);
                if (want != got) { if (firstbad < 0) firstbad = (o - st[b]) >> 1; bad++; }
            }
            printf("  comparaison banque %d : %ld mots, %ld différents (premier au mot %x)\n", b, n, bad, firstbad);
        }
    };
    mkdir("out", 0755);

    top = new Vsim_s16;
    sdr = new SDRAMModel(9, getenv("S16_DIAG") != nullptr);        // W9825G6KH : 512 colonnes
    top->dipsw = dip;
    top->joy1 = top->joy2 = 0; top->start_btn = 0; top->coin_btn = 0; top->service = 0;
    top->menu_btn = 0x2000;                  // menu : manette 1 présente, rien d'appuyé
    top->rst_req = 1; top->pll_locked = 0;   // PLL non verrouillée : remise à zéro de jtframe_board
    for (int i = 0; i < 64; i++) tick();
    top->rst_req = 0; top->pll_locked = 1;
    // attente de l'initialisation de la SDRAM (100 us)
    for (int i = 0; i < 12000; i++) tick();

    if (menu_mode) {
        // le menu lit la carte, trouve ARCADE/boot.rom et l'envoie ; on attend qu'il lâche le jeu
        bool seen = false; uint64_t t = ticks;
        while (!(seen && !top->menu_reset_o)) {
            tick();
            if (top->menu_reset_o) seen = true;
            if (((ticks - t) % 25175000ULL) == 0) { printf("menu : %.1f s simulées\n", (ticks - t) / 50.35e6); fflush(stdout); }
            if (ticks - t > 1510000000ULL) { printf("ERREUR : le menu n'a pas lancé de jeu (30 s simulées)\n"); return 1; }
            if (Verilated::gotFinish()) return 1;
        }
        printf("Jeu chargé par le menu en %.2f s simulées\n", (ticks - t) / 50.35e6);
    } else {
    // Chargement par le bus ioctl, un octet toutes les 8 périodes
    top->ioctl_rom = 1;
    for (int i = 0; i < 16; i++) tick();
    for (size_t a = 0; a < rom.size(); a++) {
        top->ioctl_addr = a; top->ioctl_dout = rom[a]; top->ioctl_wr = 1; tick();
        top->ioctl_wr = 0;
        for (int k = 0; k < 7; k++) tick();
        if ((a & 0x3ffff) == 0) { printf("chargement %zu Ko\r", a >> 10); fflush(stdout); }
    }
    for (int i = 0; i < 64; i++) tick();
    top->ioctl_rom = 0;
    int guard = 0;
    while (top->dwnld_busy && guard++ < 1000000) tick();
    printf("ROM chargée (%llu périodes)          \n", (unsigned long long)ticks);
    }
    if (getenv("S16_DIAG") && !rom.empty()) {   // début de chaque banque comparé au fichier
        const uint32_t start[4] = { 0, 0x40000, 0x88000, 0x100000 };   // plan 16A (macros.def)
        for (int b = 0; b < 4; b++) {
            uint32_t o = 32 + start[b];
            printf("ROM  b%d :", b); for (int i = 0; i < 6; i++) printf(" %02x%02x", rom[o+2*i], rom[o+1+2*i]);
            printf("\nSDRAM b%d :", b); for (int i = 0; i < 6; i++) printf(" %04x", sdr->read_word(b, i));
            printf("\n");
            int nz = 0, first = -1;
            for (int i = 0; i < sdr->bank_word_len(); i++) if (sdr->read_word(b, i)) { nz++; if (first < 0) first = i; }
            printf("  banque %d : %d mots non nuls, premier en %x\n", b, nz, first);
        }
        compare_banks();
    }

    // Boucle d'images
    const int W = 320, H = 224;
    std::vector<uint32_t> img(W * H, 0);
    int frame = 0, x = 0, y = 0;
    bool last_vb = false, last_hb = false;
    FILE* wav = wav_path ? fopen(wav_path, "wb") : nullptr;
    uint32_t wav_bytes = 0; bool last_sample = false;
    uint64_t t0 = ticks;
    if (wav) wav_header(wav, 0, 0);
    int lines = 0, maxx = 0; long lit = 0;
    bool verbose = getenv("S16_DIAG") != nullptr;
    // S16_PCHIST=n : histogramme des adresses du 68000 pendant l'image n
    int pchist_frame = getenv("S16_PCHIST") ? atoi(getenv("S16_PCHIST")) : -1;
    std::map<uint32_t, long> pchist;
    while (frame < max_frames) {
        tick();
        if (frame == pchist_frame) pchist[(uint32_t)top->dbg_a << 1]++;
        if (verbose) {  // premiers cycles de bus du 68000 (front descendant de DTACKn)
            static bool last_dtack = true; static int ncyc = 0;
            bool dt = top->dbg_flags & 1;
            if (!dt && last_dtack && ncyc < 40) {
                ncyc++;
                printf("cycle %2d image %d : A=%06x din=%04x rom=%04x ok=%d cs=%d dec=%d 1089=%d 1094=%d\n", ncyc, frame,
                    (uint32_t)top->dbg_a << 1, top->dbg_din, top->dbg_rom, (top->dbg_flags >> 6) & 1, (top->dbg_flags >> 5) & 1,
                    (top->dbg_flags >> 4) & 1, (top->dbg_flags >> 3) & 1, (top->dbg_flags >> 2) & 1);
            }
            last_dtack = dt;
        }
        if (verbose) {  // trace des adresses avant la première exception « ligne F » (vecteur 0x2c)
            static uint32_t ring[1024], last_a = ~0u; static unsigned nr = 0; static bool done = false;
            uint32_t a = (uint32_t)top->dbg_a << 1;
            if (!done && a != last_a) {
                if (a == 0x2c && nr > 0) {
                    done = true;
                    printf("Première lecture du vecteur 0x2c, image %d. Adresses précédentes :\n", frame);
                    unsigned n = nr < 1024 ? nr : 1024;
                    for (unsigned i = 0; i < n; i++) printf("%06x%c", ring[(nr - n + i) & 1023], (i % 12 == 11) ? '\n' : ' ');
                    printf("\n");
                }
                ring[nr++ & 1023] = a; last_a = a;
            }
        }
        if (frame == pchist_frame + 1 && !pchist.empty()) {
            std::vector<std::pair<long, uint32_t>> v;
            for (auto& e : pchist) v.push_back({e.second, e.first});
            std::sort(v.rbegin(), v.rend());
            printf("Adresses 68000 les plus fréquentes (image %d) :\n", pchist_frame);
            for (size_t i = 0; i < v.size() && i < 24; i++) printf("  %06x : %ld\n", v[i].second, v[i].first);
            pchist.clear();
        }
        // son
        if (wav && top->audio_sample && !last_sample) {
            int16_t l = top->audio_l, r = top->audio_r;
            fwrite(&l, 2, 1, wav); fwrite(&r, 2, 1, wav); wav_bytes += 4;
        }
        last_sample = top->audio_sample;
        // image : pixels actifs à la cadence pxl_cen
        if (top->pxl_cen) {
            bool vb = !top->LVBL, hb = !top->LHBL;
            if (!vb && !hb) {
                if (top->vid_r | top->vid_g | top->vid_b) lit++;
                if (x < W && y < H) {
                    uint32_t r = top->vid_r, g = top->vid_g, b = top->vid_b;
                    img[y * W + x] = ((r << 3 | r >> 2) << 16) | ((g << 3 | g >> 2) << 8) | (b << 3 | b >> 2);
                }
                x++;
            }
            if (hb && !last_hb && !vb) { if (x > maxx) maxx = x; x = 0; y++; lines++; }
            if (vb && !last_vb) {           // début du retour vertical : fin d'image
                if (ppm.count(frame) || (ppm_every && frame % ppm_every == 0)) write_ppm(img, W, H, frame);
                if (verbose || frame < 3)
                    printf("image %d : %d lignes, %d points/ligne, %ld points allumés, SDRAM lect. %llu/%llu/%llu/%llu écr. %llu\n",
                        frame, lines, maxx, lit, (unsigned long long)n_rd[0], (unsigned long long)n_rd[1],
                        (unsigned long long)n_rd[2], (unsigned long long)n_rd[3], (unsigned long long)n_wr[0]);
                lines = 0; maxx = 0; lit = 0;
                for (int b = 0; b < 4; b++) n_rd[b] = n_wr[b] = 0;
                frame++;
                if (verbose && frame == 5) compare_banks();
                if (verbose && frame == 3 && getenv("S16_SDRTRACE")) sdr_trace = 1;
                if (frame % 50 == 0) {
                    printf("image %d (%.1f s simulées)\n", frame, (ticks - t0) * 2 * HALF_PS * 1e-12);
                    fflush(stdout);
                }
                // commandes de l'image suivante
                uint32_t bits = 0;
                for (auto& p : presses) if (frame >= p.f1 && frame <= p.f2) bits |= 1u << p.bit;
                top->joy1 = bits & 0x1ff;
                top->start_btn = ((bits >> 9) & 1) | (((bits >> 11) & 1) << 1);
                top->coin_btn  = ((bits >> 10) & 1) | (((bits >> 12) & 1) << 1);
            }
            if (!vb && last_vb) y = 0;
            last_vb = vb; last_hb = hb;
        }
    }
    if (wav) {
        uint32_t rate = (uint32_t)(wav_bytes / 4 / ((ticks - t0) * 2 * HALF_PS * 1e-12));
        fseek(wav, 0, SEEK_SET); wav_header(wav, rate, wav_bytes); fclose(wav);
        printf("son : %u échantillons à %u Hz\n", wav_bytes / 4, rate);
    }
    top->final();
    delete top;
    return 0;
}
