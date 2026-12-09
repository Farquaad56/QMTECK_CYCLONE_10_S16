// Menu affiche par-dessus l'image du jeu (OSD) : ecran texte de 40 colonnes x 30 lignes,
// caracteres 8x8 agrandis x2 (cases de 16x16 pixels) sur tout le 640x480.
//
// Memoire texte : 30 lignes x 64 cases (seules les 40 premieres sont affichees),
// un mot de 11 bits par case, ecrit par le processeur du menu (domaine clk_sys) :
//   bits 7..0  : caractere (police : ASCII, 0x80-0x9F blocs, 0xA0-0xFF Latin-1)
//   bits 9..8  : couleur  0 blanc, 1 jaune, 2 cyan, 3 gris
//   bit  10    : inverse (texte sombre sur fond de la couleur : ligne selectionnee)
// Quand le menu est visible, l'image du jeu est assombrie et teintee de bleu dessous.
//
// Alignement : meme pipeline que video_rotate_scale (anticipation de 3 pixels, 4 registres),
// de sorte que la sortie du menu tombe sur le meme pixel que rgb_in ; le melange final est
// combinatoire.
module osd_text (
    // ---- ecriture (processeur)
    input  logic        clk_sys,
    input  logic        we,
    input  logic [10:0] waddr,        // ligne * 64 + colonne
    input  logic [10:0] wdata,
    input  logic        visible_sys,  // menu visible (domaine clk_sys)
    // ---- affichage
    input  logic        clk_pixel,
    input  logic [9:0]  cx,
    input  logic [9:0]  cy,
    input  logic [23:0] rgb_in,
    output logic [23:0] rgb_out
);
    localparam int LAT = 3;

    // ---------------------------------------------------------------- memoires
    logic [10:0] tram [0:2047];
    always_ff @(posedge clk_sys)
        if (we) tram[waddr] <= wdata;

    logic [7:0] font [0:2047];
    initial $readmemh("rtl/menu/font8x8.hex", font);

    // ---------------------------------------------------------------- visibilite (resynchronisee)
    logic [1:0] vis_meta;
    logic       vis;
    always_ff @(posedge clk_pixel) begin
        vis_meta <= {vis_meta[0], visible_sys};
        vis      <= vis_meta[1];
    end

    // ---------------------------------------------------------------- pipeline
    // pixel anticipe : cx + 3 (en passant a la ligne suivante au bout des 800 points)
    logic [9:0] px, py;
    always_comb begin
        if (cx + 10'(LAT) >= 10'd800) begin
            px = cx + 10'(LAT) - 10'd800;
            py = (cy == 10'd524) ? 10'd0 : cy + 10'd1;
        end else begin
            px = cx + 10'(LAT);
            py = cy;
        end
    end

    logic [10:0] taddr;
    logic [2:0]  frow1, frow2;
    logic [2:0]  fcol1, fcol2, fcol3;
    logic        in1, in2, in3;
    logic [10:0] tq;
    logic [7:0]  fbits;
    logic [2:0]  attr3;
    logic        on4, in4;
    logic [2:0]  attr4;

    always_ff @(posedge clk_pixel) begin
        // etage 1 : adresse de la case
        in1   <= (px < 10'd640) && (py < 10'd480);
        taddr <= {py[8:4], 6'(px[9:4])};
        frow1 <= py[3:1];
        fcol1 <= px[3:1];
        // etage 2 : lecture du caractere
        tq    <= tram[taddr];
        frow2 <= frow1;
        fcol2 <= fcol1;
        in2   <= in1;
        // etage 3 : lecture de la ligne de pixels du caractere
        fbits <= font[{tq[7:0], frow2}];
        attr3 <= tq[10:8];
        fcol3 <= fcol2;
        in3   <= in2;
        // etage 4 : pixel allume ou non (bit 0 = pixel de gauche)
        on4   <= fbits[fcol3] ^ attr3[2];
        attr4 <= attr3;
        in4   <= in3;
    end

    // ---------------------------------------------------------------- couleurs et melange
    logic [23:0] fg, bg_inv, bg;
    always_comb begin
        case (attr4[1:0])
            2'd0: fg = 24'hFFFFFF;   // blanc
            2'd1: fg = 24'hFFE040;   // jaune
            2'd2: fg = 24'h40E0FF;   // cyan
            default: fg = 24'h909090; // gris
        endcase
        // fond normal : image du jeu assombrie (1/4) et teintee de bleu
        bg = {2'b00, rgb_in[23:18], 2'b00, rgb_in[15:10], 2'b00, rgb_in[7:2]} + 24'h000040;
        // texte inverse : texte bleu nuit sur fond de la couleur
        bg_inv = 24'h101040;
    end

    always_comb begin
        if (!vis || !in4)
            rgb_out = rgb_in;
        else if (attr4[2])                       // inverse : on4 est deja inverse
            rgb_out = on4 ? fg : bg_inv;
        else
            rgb_out = on4 ? fg : bg;
    end
endmodule
