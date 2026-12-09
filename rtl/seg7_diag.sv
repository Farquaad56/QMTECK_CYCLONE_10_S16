// Diagnostic des manettes sur l'afficheur 7 segments de la carte (3 chiffres).
//
//   chiffres 1-2 : identifiant renvoye par la manette 1 (rangee du haut de J11), en hexa
//                  point du chiffre 1 : un bouton de la manette 1 est appuye
//   chiffre 3    : directions envoyees au jeu (toutes sources confondues) :
//                  segment du haut = HAUT, du bas = BAS, haut gauche = GAUCHE, haut droit = DROITE,
//                  milieu = manette 2 detectee, point = piece ou depart envoye au jeu
//
//   41 = manette en mode numerique, 73 = mode analogique (bouton ANALOG), F3 = configuration
//   FF = aucune reponse (DAT reste a 1) : manette absente, broches ou ordre des signaux faux
//   00 = DAT reste a 0
//
// Cablage de la carte (exemple QMTECH Test11) : segments actifs a 0 (bit 0 = A ... bit 6 = G,
// bit 7 = point), selection des chiffres active a 1, dig[2] = chiffre de gauche.
module seg7_diag #(
    parameter int CLK_HZ = 24_615_000
) (
    input  logic       clk,
    input  logic [7:0] id_a,
    input  logic       btn_a,
    input  logic       pad_b,      // manette 2 detectee
    input  logic       j_up, j_down, j_left, j_right,
    input  logic       j_action,   // piece ou depart
    output logic [7:0] seg_n,
    output logic [2:0] dig
);
    localparam int T1MS = CLK_HZ / 1000;

    function automatic logic [6:0] hex7(input logic [3:0] v);   // segments G..A, actifs a 1
        case (v)
            4'h0: hex7 = 7'b0111111;  4'h1: hex7 = 7'b0000110;
            4'h2: hex7 = 7'b1011011;  4'h3: hex7 = 7'b1001111;
            4'h4: hex7 = 7'b1100110;  4'h5: hex7 = 7'b1101101;
            4'h6: hex7 = 7'b1111101;  4'h7: hex7 = 7'b0000111;
            4'h8: hex7 = 7'b1111111;  4'h9: hex7 = 7'b1101111;
            4'hA: hex7 = 7'b1110111;  4'hB: hex7 = 7'b1111100;
            4'hC: hex7 = 7'b0111001;  4'hD: hex7 = 7'b1011110;
            4'hE: hex7 = 7'b1111001;  default: hex7 = 7'b1110001;   // F
        endcase
    endfunction

    logic [$clog2(T1MS+1)-1:0] tick = '0;
    logic [1:0] pos = '0;

    always_ff @(posedge clk) begin
        if (tick == T1MS[$bits(tick)-1:0]) begin
            tick <= '0;
            pos  <= (pos == 2'd2) ? 2'd0 : pos + 2'd1;
        end else
            tick <= tick + 1'b1;

        case (pos)
            2'd0:    begin dig <= 3'b100; seg_n <= ~{btn_a, hex7(id_a[7:4])}; end
            2'd1:    begin dig <= 3'b010; seg_n <= ~{1'b0,  hex7(id_a[3:0])}; end
            //                                   DP        G      F       E     D       C     B        A
            default: begin dig <= 3'b001; seg_n <= ~{j_action, pad_b, j_left, 1'b0, j_down, 1'b0, j_right, j_up}; end
        endcase
    end
endmodule
