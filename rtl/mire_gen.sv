// Repris sans modification de FPGA_SNES (rtl/snes_video.sv, module mire_gen).
// ============================================================================
// Mires de réglage, reprises de PuceArcade JammaGui (crates/puce-jamma-gui/src/mire.rs),
// dessinées en 256 x 240 (comme pour la NES), pixel par pixel (sans mémoire) :
//   0 géométrie (v0 blanc, v1 gris)   1 convergence (v0 points, v1 croix, v2 grille fine)
//   2 overscan                        3 barres de couleur (v0 75 %, v1 100 %)
//   4 pureté (v0 rouge, v1 vert, v2 bleu, v3 blanc, v4 gris 50 %, v5 noir)
//   5 contraste   6 luminosité (noirs)   7 dégradés RVB (v0 continus, v1 16 paliers)
//   8 gamma       9 netteté             10 mouvement (v0 lent, v1 rapide)
// Mêmes formes, positions et couleurs que le GUI pour 256 x 240 (police 3 x 5 agrandie x2).
module mire_gen (
	input  logic  [7:0] x,       // 0..255
	input  logic  [7:0] y,       // 0..239
	input  logic  [3:0] id,
	input  logic  [2:0] vr,      // variante
	input  logic  [8:0] bar_x,   // mouvement : bord droit de la barre (0..265)
	input  logic  [8:0] sq_x,    // mouvement : bord gauche du carré (0..216)
	output logic [23:0] rgb
);
	localparam logic [23:0] WHITE = 24'hFFFFFF, BLACK = 24'h000000;

	function automatic [23:0] gray(input [7:0] v);
		gray = {v, v, v};
	endfunction

	// graduations de la grille : 16 cases de large, 15 de haut (cells() du GUI)
	function automatic logic xtick(input [7:0] px);
		xtick = 1'b0;
		for (int i = 0; i <= 16; i++) if (int'(px) == (i * 255 + 8) / 16) xtick = 1'b1;
	endfunction
	function automatic logic ytick(input [7:0] py);
		ytick = 1'b0;
		for (int j = 0; j <= 15; j++) if (int'(py) == (j * 239 + 7) / 15) ytick = 1'b1;
	endfunction
	function automatic logic xnear(input [7:0] px);   // à 3 points au plus d'une graduation
		xnear = 1'b0;
		for (int i = 0; i <= 16; i++)
			if (int'(px) >= (i * 255 + 8) / 16 - 3 && int'(px) <= (i * 255 + 8) / 16 + 3) xnear = 1'b1;
	endfunction
	function automatic logic ynear(input [7:0] py);
		ynear = 1'b0;
		for (int j = 0; j <= 15; j++)
			if (int'(py) >= (j * 239 + 7) / 15 - 3 && int'(py) <= (j * 239 + 7) / 15 + 3) ynear = 1'b1;
	endfunction

	// police 3 x 5 du GUI : codes 0-9 chiffres, 10 '%', 11 '.', 15 fin
	function automatic [2:0] glyph(input [3:0] c, input [2:0] row);
		logic [14:0] g;
		case (c)
			4'd0:  g = {3'd7, 3'd5, 3'd5, 3'd5, 3'd7};
			4'd1:  g = {3'd2, 3'd6, 3'd2, 3'd2, 3'd7};
			4'd2:  g = {3'd7, 3'd1, 3'd7, 3'd4, 3'd7};
			4'd3:  g = {3'd7, 3'd1, 3'd3, 3'd1, 3'd7};
			4'd4:  g = {3'd5, 3'd5, 3'd7, 3'd1, 3'd1};
			4'd5:  g = {3'd7, 3'd4, 3'd7, 3'd1, 3'd7};
			4'd6:  g = {3'd7, 3'd4, 3'd7, 3'd5, 3'd7};
			4'd7:  g = {3'd7, 3'd1, 3'd2, 3'd2, 3'd2};
			4'd8:  g = {3'd7, 3'd5, 3'd7, 3'd5, 3'd7};
			4'd9:  g = {3'd7, 3'd5, 3'd7, 3'd1, 3'd7};
			4'd10: g = {3'd5, 3'd1, 3'd2, 3'd4, 3'd5};
			4'd11: g = {3'd0, 3'd0, 3'd0, 3'd0, 3'd2};
			default: g = '0;
		endcase
		glyph = g[14 - 3 * row -: 3];
	endfunction

	// texte s (4 codes de 4 bits, le premier en tête) en (lx, ly), agrandi x2 : 8 points par caractère
	function automatic logic txt(input [7:0] px, input [7:0] py, input int lx, input int ly, input [15:0] s);
		int dx, dy;
		logic [3:0] c;
		logic [2:0] b;
		dx  = int'(px) - lx;
		dy  = int'(py) - ly;
		txt = 1'b0;
		if (dx >= 0 && dx < 32 && dy >= 0 && dy < 10) begin
			c = s[15 - 4 * (dx / 8) -: 4];
			b = glyph(c, 3'(dy / 2));
			if (c != 4'd15 && (dx / 2) % 4 != 3) txt = b[2 - (dx / 2) % 4];
		end
	endfunction

	// nombre n (0 à 100) suivi ou non de '%'
	function automatic [15:0] num(input int n, input logic pct);
		if (n >= 100)     num = pct ? 16'h100A : 16'h100F;
		else if (n >= 10) num = {4'(n / 10), 4'(n % 10), pct ? 4'hA : 4'hF, 4'hF};
		else              num = {4'(n), pct ? 4'hA : 4'hF, 8'hFF};
	endfunction

	// cercles (anneaux d'un point d'épaisseur), en quarts de point
	logic signed [11:0] dxb, dyb, dxc, dyc;
	logic        [21:0] d2b, d2c;
	logic               ring;
	always_comb begin
		dxb = $signed({2'b0, x, 2'b0}) - 12'sd512;            // centre (128, 120), rayon 108
		dyb = $signed({2'b0, y, 2'b0}) - 12'sd480;
		dxc = $signed({2'b0, x, 2'b0}) - (x < 8'd128 ? 12'sd115 : 12'sd909);   // coins : centres 28,8 / 227,2
		dyc = $signed({2'b0, y, 2'b0}) - (y < 8'd120 ? 12'sd115 : 12'sd845);   // et 211,2 ; rayon 25,92
		d2b = 22'(dxb * dxb) + 22'(dyb * dyb);
		d2c = 22'(dxc * dxc) + 22'(dyc * dyc);
		ring = (d2b >= 22'd184896 && d2b <= 22'd188352) || (d2c >= 22'd10400 && d2c <= 22'd11232);
	end

	logic [23:0] c;
	logic [7:0]  l, v;
	int          bi, x0, x1, dxo, dyo, len, p;
	logic [23:0] main_c [0:6];
	logic [23:0] osc [0:5];

	always_comb begin
		c = BLACK;
		l = vr[0] ? 8'hFF : 8'hBF;
		main_c = '{{l, l, l}, {l, l, 8'h00}, {8'h00, l, l}, {8'h00, l, 8'h00},
		           {l, 8'h00, l}, {l, 8'h00, 8'h00}, {8'h00, 8'h00, l}};
		osc = '{24'hFF0000, 24'hFFFF00, 24'h00FF00, 24'h00FFFF, 24'h4060FF, 24'hFF00FF};
		bi = 0; x0 = 0; x1 = 0; dxo = 0; dyo = 0; len = 0; p = 0; v = '0;
		case (id)
			4'd0: // géométrie
				if (xtick(x) || ytick(y) || (x >= 8'd127 && x <= 8'd129) || (y >= 8'd119 && y <= 8'd121) || ring)
					c = vr[0] ? gray(8'd128) : WHITE;
			4'd1: // convergence
				case (vr)
					3'd0:    if (xtick(x) && ytick(y)) c = WHITE;
					3'd1:    if ((ytick(y) && xnear(x)) || (xtick(x) && ynear(y))) c = WHITE;
					default: if (x[2:0] == 3'd0 || y[2:0] == 3'd0) c = WHITE;
				endcase
			4'd2: begin // overscan : cadres de 0 à 10 %, légende au centre, graduations
				for (int i = 0; i < 6; i++) begin
					dxo = 256 * i / 100;
					dyo = 240 * i / 100;
					if (((int'(x) == dxo || int'(x) == 255 - dxo) && int'(y) >= dyo && int'(y) <= 239 - dyo) ||
					    ((int'(y) == dyo || int'(y) == 239 - dyo) && int'(x) >= dxo && int'(x) <= 255 - dxo))
						c = osc[i];
					if (int'(x) >= 108 && int'(x) < 118 && int'(y) >= 78 + 14 * i && int'(y) < 88 + 14 * i)
						c = osc[i];
					if (txt(x, y, 124, 78 + 14 * i, num(2 * i, 1'b1))) c = osc[i];
				end
				for (int i = 0; i < 6; i++) begin
					dxo = 256 * i / 100;
					dyo = 240 * i / 100;
					len = (i % 2 == 0) ? 8 : 4;
					if ((int'(x) == dxo || int'(x) == 255 - dxo) && int'(y) >= 120 - len && int'(y) < 120 + len) c = WHITE;
					if ((int'(y) == dyo || int'(y) == 239 - dyo) && int'(x) >= 128 - len && int'(x) < 128 + len) c = WHITE;
				end
			end
			4'd3: begin // barres de couleur
				for (int i = 1; i < 7; i++) if (int'(x) >= i * 256 / 7) bi = i;
				if (y < 8'd160)      c = main_c[bi];
				else if (y < 8'd180) c = (bi % 2 == 1) ? BLACK : main_c[6 - bi];
				else case (bi)
					0: c = 24'h00214C;  1: c = WHITE;      2: c = 24'h32006A;
					5: c = gray(8'd10); 6: c = gray(8'd20); default: c = BLACK;
				endcase
			end
			4'd4: // pureté
				case (vr)
					3'd0: c = 24'hFF0000;  3'd1: c = 24'h00FF00;  3'd2: c = 24'h0000FF;
					3'd3: c = WHITE;       3'd4: c = gray(8'd128); default: c = BLACK;
				endcase
			4'd5: // contraste : 11 paliers en haut, 6 blancs (90 à 100 %) en bas
				if (y < 8'd120) begin
					for (int i = 1; i < 11; i++) if (int'(x) >= i * 256 / 11) bi = i;
					c = gray(8'((bi * 255 + 5) / 10));
					for (int i = 0; i < 11; i++)
						if (txt(x, y, i * 256 / 11 + 4, 106, num(i * 10, 1'b0))) c = (i < 5) ? WHITE : BLACK;
				end else begin
					for (int i = 1; i < 6; i++) if (int'(x) >= i * 256 / 6) bi = i;
					c = gray(8'(230 + 5 * bi));
					for (int i = 0; i < 6; i++)
						if (txt(x, y, i * 256 / 6 + 4, 226, num(90 + 2 * i, 1'b0))) c = BLACK;
				end
			4'd6: begin // luminosité : noirs à 2, 5 et 10 %, références gris et blanc
				for (int i = 0; i < 3; i++) begin
					x0 = 256 * (2 + 3 * i) / 12;
					if (int'(x) >= x0 && int'(x) < x0 + 42 && y >= 8'd40 && y < 8'd160)
						c = gray(i == 0 ? 8'd5 : i == 1 ? 8'd12 : 8'd25);
					if (txt(x, y, x0, 166, num(i == 0 ? 2 : i == 1 ? 5 : 10, 1'b1))) c = gray(8'd128);
				end
				if (y >= 8'd200 && y < 8'd220) begin
					if (x >= 8'd102 && x < 8'd153)     c = WHITE;
					else if (x >= 8'd51 && x < 8'd102) c = gray(8'd128);
				end
			end
			4'd7: begin // dégradés : blanc, rouge, vert, bleu
				v = vr[0] ? 8'({4'd0, x[7:4]} * 8'd17) : x;
				if (y < 8'd60)       c = {v, v, v};
				else if (y < 8'd120) c = {v, 16'h0000};
				else if (y < 8'd180) c = {8'h00, v, 8'h00};
				else                 c = {16'h0000, v};
			end
			4'd8: begin // gamma : trame noir et blanc, carrés de gamma 1.8, 2.2, 2.5
				c = (x[0] == y[0]) ? WHITE : BLACK;
				for (int i = 0; i < 3; i++) begin
					x0 = 256 * (1 + 3 * i) / 10 + 6;
					if (int'(x) >= x0 && int'(x) < x0 + 51) begin
						if (y >= 8'd80 && y < 8'd160)  c = gray(i == 0 ? 8'd174 : i == 1 ? 8'd186 : 8'd193);
						if (y >= 8'd160 && y < 8'd178) c = BLACK;
					end
					if (txt(x, y, x0 + 4, 162, i == 0 ? 16'h1B8F : i == 1 ? 16'h2B2F : 16'h2B5F)) c = WHITE;
				end
			end
			4'd9: begin // netteté : rayures de 1 à 4 points, verticales en haut, horizontales en bas
				c = gray(8'd128);
				for (int i = 0; i < 4; i++) begin
					p  = i + 1;
					x0 = i * 64 + 8;
					x1 = (i + 1) * 64 - 8;
					if (int'(x) >= x0 && int'(x) < x1) begin
						if (y >= 8'd24 && y < 8'd108)  c = ((int'(x) - x0) % (2 * p) < p) ? WHITE : BLACK;
						if (y >= 8'd132 && y < 8'd216) c = ((int'(y) - 132) % (2 * p) < p) ? WHITE : BLACK;
					end
					if (txt(x, y, x0, 10, num(p, 1'b0))) c = WHITE;
				end
			end
			4'd10: begin // mouvement : barre qui défile, carré qui rebondit, graduations fixes
				c = gray(8'd64);
				if (y < 8'd120 && {1'b0, x} < bar_x && {1'b0, x} + 9'd10 >= bar_x) c = WHITE;
				if (y >= 8'd160 && y < 8'd200 && {1'b0, x} >= sq_x && {1'b0, x} < sq_x + 9'd40) c = 24'hFFFF00;
				if (x[3:0] == 4'd0 && y >= 8'd120 && y < 8'd140) c = WHITE;
			end
			default: c = BLACK;
		endcase
		rgb = c;
	end
endmodule
