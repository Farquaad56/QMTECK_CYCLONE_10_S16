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
    SDRAMOutputs o = sdr->tick(p, simtime_ps);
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
    if (argc < 2) { fprintf(stderr, "usage : %s jeu.rom [options]\n", argv[0]); return 2; }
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
        } else { fprintf(stderr, "option inconnue : %s\n", argv[i]); return 2; }
    }

    FILE* f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 2; }
    std::vector<uint8_t> rom; int c;
    while ((c = fgetc(f)) != EOF) rom.push_back((uint8_t)c);
    fclose(f);
    printf("ROM %s : %zu octets, DIP %08x\n", argv[1], rom.size(), dip);
    mkdir("out", 0755);

    top = new Vsim_s16;
    sdr = new SDRAMModel(9);        // W9825G6KH : 512 colonnes
    top->dipsw = dip;
    top->joy1 = top->joy2 = 0; top->start_btn = 0; top->coin_btn = 0; top->service = 0;
    top->rst_req = 1;
    for (int i = 0; i < 64; i++) tick();
    top->rst_req = 0;
    // attente de l'initialisation de la SDRAM (100 us)
    for (int i = 0; i < 12000; i++) tick();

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
    if (getenv("S16_DIAG")) {   // début de chaque banque comparé au fichier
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
    while (frame < max_frames) {
        tick();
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
