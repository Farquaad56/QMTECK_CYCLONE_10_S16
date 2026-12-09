// Image System 16 vers HDMI 640x480, adapté de FPGA_SNES (rtl/snes_video.sv).
//
// Côté jeu (clk48) : chaque point actif (pxl_cen, LHBL et LVBL à 1) est écrit dans un
// tampon d'image double horloge de 320 x 224 en 15 bits (RGB 5-5-5, en M9K).
// Côté HDMI (clk_pixel, 25,2 MHz) : image doublée en largeur et en hauteur (640 x 448),
// centrée en hauteur (16 lignes noires en haut et en bas). 320 x 2 = 640 : pas de bande
// sur les côtés. Le System 16 tourne à 60,05 Hz environ et l'écran à 60 Hz : une
// déchirure peut apparaître de temps en temps (comme pour la NES et la SNES).
//
// Effets d'écran et mires repris tels quels de FPGA_SNES (scanlines, couleur, masque ;
// détails dans ce projet) ; seules les dimensions changent : 320 points par ligne de jeu,
// mires en 256 x 240 doublées (512 x 480) et centrées en largeur.
//
// Options (registre CORE_CFG du menu, domaine clk_sys), comme FPGA_SNES :
//   bits 2..0   scanlines : 0 non, 1 standard, 2 adaptatives, 3 faisceau gaussien
//   bit  3      mire affichée à la place du jeu ; bits 7..4 mire, bits 10..8 variante
//   bits 15..11 standard : profondeur / 5 (0 à 19, soit 0 à 95 %)
//   bits 19..16 adaptatives : pixels sombres / 10 ; bits 23..20 pixels clairs / 10
//   bits 25..24 masque : 0 aucun, 1 Trinitron, 2 fentes (moniteur d'arcade)
//   bits 29..26 force du masque / 10 (0 à 10)
//   bits 31..30 couleur : 0 neutre, 1 gamma 1,10, 2 arcade (gamma 1,10, 9 300 K, noir 2 %)
module s16_video (
	input  logic        clk_sys,     // horloge du jeu (clk48)
	input  logic        pxl_cen,
	input  logic  [4:0] r, g, b,
	input  logic        LHBL,        // 1 = point actif de la ligne
	input  logic        LVBL,        // 1 = ligne active
	input  logic [31:0] cfg,         // options vidéo (domaine du menu, resynchronisées ici)

	input  logic        clk_pixel,
	input  logic  [9:0] cx,
	input  logic  [9:0] cy,
	output logic [23:0] rgb
);
	localparam int W   = 320;
	localparam int H   = 224;
	localparam int Y0  = 16;   // (480 - 448) / 2
	localparam int MX0 = 64;   // mires : (640 - 512) / 2
	localparam int LAT = 6;    // étages : adresse, lecture + mire, couleur, scanlines, couleur, masque

	// ------------------------------------------------------------ écriture
	logic        old_hb, old_vb;
	logic  [8:0] xs;           // point dans la ligne (0..319)
	logic  [7:0] ys;           // ligne visible (0..223)
	logic [16:0] line_base;    // ys * 320
	logic        line_seen;
	logic        we;
	logic [16:0] waddr;
	logic [14:0] wdata;

	always_ff @(posedge clk_sys) begin
		we <= 1'b0;
		if (pxl_cen) begin
			old_hb <= LHBL;
			old_vb <= LVBL;
			if (!LVBL) begin
				ys <= '0; xs <= '0; line_base <= '0; line_seen <= 1'b0;
			end else begin
				if (!LHBL && old_hb && line_seen) begin       // fin d'une ligne visible
					ys        <= ys + 8'd1;
					line_base <= line_base + 17'(W);
					line_seen <= 1'b0;
				end
				if (!LHBL) xs <= '0;
				else begin
					line_seen <= 1'b1;
					xs <= xs + 9'd1;
					if (xs < 9'(W) && ys < 8'(H)) begin
						we    <= 1'b1;
						waddr <= line_base + 17'(xs);
						wdata <= {r, g, b};
					end
				end
			end
		end
	end

	logic [14:0] fb [0:W*H-1];
	always_ff @(posedge clk_sys)
		if (we) fb[waddr] <= wdata;

	// ------------------------------------------------------------ options (resynchronisées)
	// prises en compte une fois par image, sous l'image visible
	logic [31:0] cfg_m1, cfg_m2, opt;
	always_ff @(posedge clk_pixel) begin
		cfg_m1 <= cfg;
		cfg_m2 <= cfg_m1;
		if (cx == 10'd0 && cy == 10'd480) opt <= cfg_m2;
	end
	wire [2:0] scan    = opt[2:0];
	wire       mire_on = opt[3];
	wire [4:0] depth5  = opt[15:11];
	wire [3:0] dk10    = opt[19:16];
	wire [3:0] br10    = opt[23:20];
	wire [1:0] mask    = opt[25:24];
	wire [3:0] force10 = opt[29:26];
	wire [1:0] colmode = opt[31:30];

	// mire de mouvement : barre et carré avancent de 2 (ou 8) points par image
	logic [8:0] bar_x = '0, sq_t = '0;
	wire  [8:0] spd   = opt[8] ? 9'd8 : 9'd2;
	wire  [9:0] bar_n = 10'(bar_x) + 10'(spd);
	wire  [9:0] sq_n  = 10'(sq_t) + 10'(spd);
	always_ff @(posedge clk_pixel)
		if (cx == 10'd0 && cy == 10'd480) begin
			bar_x <= (bar_n >= 10'd266) ? 9'(bar_n - 10'd266) : 9'(bar_n);
			sq_t  <= (sq_n  >= 10'd432) ? 9'(sq_n  - 10'd432) : 9'(sq_n);
		end
	wire [8:0] sq_x = (sq_t < 9'd216) ? sq_t : 9'(10'd432 - 10'(sq_t));

	// ------------------------------------------------------------ lecture
	// jeu : 640 x 448 à partir de la ligne Y0 ; mire : 512 x 480 à partir de la colonne MX0
	logic [10:0] ox, oxm, oy;
	always_comb begin
		ox  = 11'(cx) + 11'(LAT);
		oxm = 11'(cx) + 11'(LAT) - 11'(MX0);
		oy  = mire_on ? 11'(cy) : 11'(cy) - 11'(Y0);
	end

	logic        vis1, vis2, vis3, vis4, vis5;
	logic        odd1, odd2, odd3;
	logic [16:0] raddr;
	logic  [8:0] gx1, gx2, gx3;                // colonne du jeu (0..319) ou de la mire (0..255)
	logic  [7:0] mx1, my1, my2;
	logic  [9:0] px1, px2, px3, px4, px5;      // position dans l'image affichée (pour le masque)
	logic  [1:0] py1, py2, py3, py4, py5;
	logic [14:0] q;
	logic [23:0] mire_rgb, mire2, base3, prev3, lbq, scan4, lut5;

	mire_gen u_mire (
		.x (mx1), .y (my1), .id (opt[7:4]), .vr (opt[10:8]),
		.bar_x (bar_x), .sq_x (sq_x), .rgb (mire_rgb)
	);

	// tampon d'une ligne : ligne précédente, telle qu'affichée (après palette ou mire)
	logic [23:0] linebuf [0:W-1];

	// couleur : gamma, température, noir (table calculée par tools/make_crt_lut.py)
	logic [7:0] lut_r [0:1023], lut_g [0:1023], lut_b [0:1023];
	initial begin
		$readmemh("rtl/crt_lut_r.hex", lut_r);
		$readmemh("rtl/crt_lut_g.hex", lut_g);
		$readmemh("rtl/crt_lut_b.hex", lut_b);
	end

	wire [7:0] oy_line = oy[8:1];
	always_ff @(posedge clk_pixel) begin
		// étage 1 : adresse
		vis1  <= mire_on ? (cy < 10'd480 && oxm < 11'd512)
		                 : (ox < 11'd640 && cy >= 10'(Y0) && oy < 11'd448);
		raddr <= {1'b0, oy_line, 8'd0} + {3'b0, oy_line, 6'd0} + 17'(ox[9:1]);   // ligne x 320 + colonne
		gx1   <= mire_on ? {1'b0, oxm[8:1]} : ox[9:1];
		mx1   <= oxm[8:1];
		my1   <= oy[8:1];
		odd1  <= oy[0];
		px1   <= ox[9:0];
		py1   <= cy[1:0];
		// étage 2 : lecture du tampon et de la ligne précédente, calcul de la mire
		vis2  <= vis1;  odd2 <= odd1;  gx2 <= gx1;  my2 <= my1;  px2 <= px1;  py2 <= py1;
		q     <= fb[raddr];
		lbq   <= linebuf[gx1];
		mire2 <= mire_rgb;
		// étage 3 : palette ou mire
		vis3  <= vis2;  odd3 <= odd2;  gx3 <= gx2;  px3 <= px2;  py3 <= py2;
		base3 <= !vis2 ? 24'h000000 : mire_on ? mire2 : rgb555(q);
		prev3 <= (my2 == 8'd0) ? 24'h000000 : lbq;
		// étage 4 : scanlines
		vis4  <= vis3;  px4 <= px3;  py4 <= py3;
		scan4 <= scanlines(base3, prev3, odd3);
		// étage 5 : couleur
		vis5  <= vis4;  px5 <= px4;  py5 <= py4;
		lut5  <= {lut_r[{colmode, scan4[23:16]}], lut_g[{colmode, scan4[15:8]}], lut_b[{colmode, scan4[7:0]}]};
		// étage 6 : masque (bandes noires laissées noires)
		rgb   <= vis5 ? {mul_sat(lut5[23:16], g_r), mul_sat(lut5[15:8], g_g), mul_sat(lut5[7:0], g_b)} : 24'h000000;
	end

	// la ligne courante est gardée pendant sa seconde ligne HDMI (centre)
	always_ff @(posedge clk_pixel)
		if (vis3 && odd3 && gx3 < 9'(W)) linebuf[gx3] <= base3;

	// ------------------------------------------------------------ scanlines (FPGA_SNES)
	function automatic [7:0] luma(input [23:0] c);
		logic [15:0] s;
		s = 16'(c[23:16]) * 16'd77 + 16'(c[15:8]) * 16'd150 + 16'(c[7:0]) * 16'd29;
		luma = s[15:8];
	endfunction

	function automatic [7:0] sat8(input [17:0] v);
		sat8 = (v > 18'd255) ? 8'd255 : v[7:0];
	endfunction

	// faisceau gaussien du préréglage arcade (ligne sombre 45 %, claire 100 %) :
	// poids à mi-chemin de deux lignes (d = 0,5), en 256e, selon la valeur du canal / 8
	function automatic [7:0] beam_w(input [4:0] l);
		case (l)
			5'd0:  beam_w = 8'd9;   5'd1:  beam_w = 8'd12;  5'd2:  beam_w = 8'd15;  5'd3:  beam_w = 8'd18;
			5'd4:  beam_w = 8'd21;  5'd5:  beam_w = 8'd25;  5'd6:  beam_w = 8'd28;  5'd7:  beam_w = 8'd32;
			5'd8:  beam_w = 8'd36;  5'd9:  beam_w = 8'd41;  5'd10: beam_w = 8'd45;  5'd11: beam_w = 8'd49;
			5'd12: beam_w = 8'd53;  5'd13: beam_w = 8'd58;  5'd14: beam_w = 8'd62;  5'd15: beam_w = 8'd66;
			5'd16: beam_w = 8'd71;  5'd17: beam_w = 8'd75;  5'd18: beam_w = 8'd79;  5'd19: beam_w = 8'd83;
			5'd20: beam_w = 8'd87;  5'd21: beam_w = 8'd91;  5'd22: beam_w = 8'd95;  5'd23: beam_w = 8'd99;
			5'd24: beam_w = 8'd103; 5'd25: beam_w = 8'd106; 5'd26: beam_w = 8'd110; 5'd27: beam_w = 8'd113;
			5'd28: beam_w = 8'd117; 5'd29: beam_w = 8'd120; 5'd30: beam_w = 8'd123; default: beam_w = 8'd126;
		endcase
	endfunction

	// scanlines adaptatives (tables du GUI, data/fx.bin) pour les pixels sombres :
	// gain au centre de la ligne (somme des coefficients de la phase 0, en 256e)
	function automatic [8:0] adapt_dc(input [3:0] d);
		case (d)
			4'd0: adapt_dc = 9'd326; 4'd1: adapt_dc = 9'd320; 4'd2: adapt_dc = 9'd315; 4'd3: adapt_dc = 9'd309;
			4'd4: adapt_dc = 9'd303; 4'd5: adapt_dc = 9'd298; 4'd6: adapt_dc = 9'd290; 4'd7: adapt_dc = 9'd285;
			4'd8: adapt_dc = 9'd279; 4'd9: adapt_dc = 9'd274; default: adapt_dc = 9'd268;
		endcase
	endfunction
	// et poids de chacune des deux lignes entre deux lignes (phase 0,5, en 256e)
	function automatic [7:0] adapt_dg(input [3:0] d);
		case (d)
			4'd0: adapt_dg = 8'd0;   4'd1: adapt_dg = 8'd16;  4'd2: adapt_dg = 8'd31;  4'd3: adapt_dg = 8'd46;
			4'd4: adapt_dg = 8'd60;  4'd5: adapt_dg = 8'd74;  4'd6: adapt_dg = 8'd87;  4'd7: adapt_dg = 8'd100;
			4'd8: adapt_dg = 8'd112; 4'd9: adapt_dg = 8'd123; default: adapt_dg = 8'd134;
		endcase
	endfunction

	function automatic [23:0] scanlines(input [23:0] a, input [23:0] p, input logic centre);
		logic [7:0]  la, lp, t, bt, dt, ca, cp;
		logic [8:0]  dc, cg;
		logic signed [9:0]  gw;
		logic signed [17:0] dif;
		logic [17:0] s;
		scanlines = a;
		la = luma(a);
		lp = luma(p);
		case (scan)
			3'd1: if (!centre) begin                                  // standard
				t = 8'((int'(depth5) * 5 * 64 + 50) / 100);           // poids de chaque ligne, en 128e
				for (int ch = 0; ch < 3; ch++) begin
					s = (18'(a[ch * 8 +: 8]) + 18'(p[ch * 8 +: 8])) * 18'(t) + 18'd64;
					scanlines[ch * 8 +: 8] = sat8(s >> 7);
				end
			end
			3'd2: if (centre) begin                                   // adaptatives, centre
				dc = adapt_dc(dk10);
				cg = dc - 9'((18'(dc) - 18'd256) * (18'(la) + 18'(la[7])) >> 8);
				for (int ch = 0; ch < 3; ch++) begin
					s = 18'(a[ch * 8 +: 8]) * 18'(cg) + 18'd128;
					scanlines[ch * 8 +: 8] = sat8(s >> 8);
				end
			end else begin                                            // adaptatives, entre deux lignes
				dt  = adapt_dg(dk10);
				bt  = 8'((int'(br10) * 1280 + 50) / 100);
				dif = (18'(signed'({1'b0, bt})) - 18'(signed'({1'b0, dt}))) * 18'(signed'({1'b0, lp} + {9'd0, lp[7]}));
				gw  = 10'(signed'({2'b0, dt})) + 10'(dif >>> 8);
				if (gw < 0) gw = '0;
				for (int ch = 0; ch < 3; ch++) begin
					s = (18'(a[ch * 8 +: 8]) + 18'(p[ch * 8 +: 8])) * 18'(gw) + 18'd128;
					scanlines[ch * 8 +: 8] = sat8(s >> 8);
				end
			end
			3'd3: if (!centre) begin                                  // faisceau gaussien
				for (int ch = 0; ch < 3; ch++) begin
					ca = a[ch * 8 +: 8];
					cp = p[ch * 8 +: 8];
					s  = 18'(ca) * 18'(beam_w(ca[7:3])) + 18'(cp) * 18'(beam_w(cp[7:3])) + 18'd128;
					scanlines[ch * 8 +: 8] = sat8(s >> 8);
				end
			end
			default: ;
		endcase
	endfunction

	// ------------------------------------------------------------ masques (FPGA_SNES)
	// gain d'une cellule (valeur c x 2560) à la force f (0 à 10) : 1 - f/10 x (1 - c), en 256e
	function automatic [8:0] mgain(input int c2560, input [3:0] f);
		mgain = 9'(256 + ((c2560 - 2560) * int'(f)) / 100);
	endfunction

	logic [8:0] k_on, k_off, k_hi, k_lo;
	logic [8:0] g_r, g_g, g_b;
	logic [9:0] x3, x6;
	logic       slot_off;
	always_comb begin
		k_on  = mgain(3584, force10);       // fentes : colonne allumée (1,4)
		k_off = mgain(640,  force10);       // fentes : éteinte (0,25)
		k_hi  = mgain(2880, force10);       // Trinitron : 72a, allumé à 112,5 %
		k_lo  = mgain(1920, force10);       // Trinitron : 00c, éteint à 75 %
		x3    = px5 % 10'd3;
		x6    = px5 % 10'd6;
		slot_off = ((py5 + ((x6 >= 10'd3) ? 2'd2 : 2'd0)) == 2'd3);
		g_r = 9'd256; g_g = 9'd256; g_b = 9'd256;
		case (mask)
			2'd1: begin  // Sony Trinitron (motif 3 x 2), monochrome
				if (x3 == 10'd2 || (py5[0] && x3 == 10'd1)) g_r = k_lo;
				else if (py5[0])                            g_r = k_hi;
				else                                        g_r = mgain(2560, force10);
				g_g = g_r;
				g_b = g_r;
			end
			2'd2: begin  // fentes (moniteur d'arcade)
				g_r = (!slot_off && (x6 == 10'd0 || x6 == 10'd3)) ? k_on : k_off;
				g_g = (!slot_off && (x6 == 10'd1 || x6 == 10'd4)) ? k_on : k_off;
				g_b = (!slot_off && (x6 == 10'd2 || x6 == 10'd5)) ? k_on : k_off;
			end
			default: ;
		endcase
	end

	function automatic [7:0] mul_sat(input [7:0] c, input [8:0] g);
		logic [17:0] s;
		s = 18'(c) * 18'(g) + 18'd128;
		mul_sat = sat8(s >> 8);
	endfunction

	function automatic [23:0] rgb555(input [14:0] c);
		rgb555 = {c[14:10], c[14:12], c[9:5], c[9:7], c[4:0], c[4:2]};
	endfunction
endmodule
