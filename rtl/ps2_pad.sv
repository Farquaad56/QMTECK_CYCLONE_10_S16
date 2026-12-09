// Lecture d'une manette PlayStation 2 (DualShock 2) par sa liaison serie de type SPI.
//
//   ATT  = CS   (actif bas, sortie FPGA)
//   CMD  = MOSI (sortie FPGA)
//   DAT  = MISO (entree FPGA, collecteur ouvert : tirage vers le haut necessaire)
//   CLK  = SCLK (repos a 1, sortie FPGA)
// Octets envoyes bit de poids faible en premier. La donnee change sur le front
// descendant de SCLK et elle est lue sur le front montant.
//
// Horloge SCLK : 125 kHz. Toutes les ~16 ms, une trame de 9 octets est envoyee : 01 42 00 00 00 00 00 00 00.
//   reponse octet 1 : identifiant (0x41 numerique, 0x73 analogique)
//   reponse octet 2 : 0x5A
//   reponse octets 3-4 : boutons (actifs a 0)
//     octet 3 : b0 SELECT, b3 START, b4 HAUT, b5 DROITE, b6 BAS, b7 GAUCHE
//     octet 4 : b2 L1, b3 R1, b4 TRIANGLE, b5 ROND, b6 CROIX, b7 CARRE
//   reponse octets 5-8 (mode analogique) : RX, RY, LX, LY (0x80 = centre)
// Sans manette, DAT reste a 1 : la trame est rejetee et tous les boutons sont relaches.
//
// L'ACK de la manette n'est pas utilise : on laisse simplement une pause entre les octets.
module ps2_pad #(
    parameter int CLK_HZ  = 24_615_000,
    parameter int SCLK_HZ = 125_000     // 125 kHz : certaines manettes (copies, sans fil) ne suivent pas 250 kHz
) (
    input  logic clk,
    input  logic reset,
    // liaison manette
    output logic ps_cs_n,
    output logic ps_mosi,
    input  logic ps_miso,
    output logic ps_sclk,
    // sorties (actives a 1)
    output logic connected,
    output logic [7:0] id,           // identifiant recu (diagnostic) : 41, 73, FF = rien
    output logic any_button,         // au moins un bouton appuye (diagnostic)
    output logic up, down, left, right,
    output logic start, select_,
    output logic b_cross, b_circle, b_square, b_triangle,
    output logic l1, r1,
    output logic l2, r2              // ajoutés pour la SNES (L2 / R2 : menu)
);
    localparam int HALF      = CLK_HZ / (2 * SCLK_HZ);         // demi-periode SCLK
    localparam int GAP       = CLK_HZ / 25_000;                // 40 us entre octets
    localparam int PERIOD    = CLK_HZ / 60;                    // une trame par ~16,7 ms
    localparam int NBYTES    = 9;

    typedef enum logic [2:0] {IDLE, SELECT_WAIT, BIT_LOW, BIT_HIGH, BYTE_GAP, DONE} state_t;
    state_t state;

    logic [$clog2(PERIOD+1)-1:0] period_cnt;
    logic [$clog2(GAP+1)-1:0]    tmr;
    logic [2:0]  bitn;
    logic [3:0]  byten;
    logic [7:0]  tx, rx;
    logic [7:0]  resp [0:NBYTES-1];
    logic [1:0]  miso_s;

    always_ff @(posedge clk) miso_s <= {miso_s[0], ps_miso};

    logic [7:0] next_tx;

    function automatic logic [7:0] cmd_byte(input logic [3:0] n);
        case (n)
            4'd0:    cmd_byte = 8'h01;
            4'd1:    cmd_byte = 8'h42;
            default: cmd_byte = 8'h00;
        endcase
    endfunction

    assign next_tx = cmd_byte(byten);

    always_ff @(posedge clk) begin
        if (reset) begin
            state      <= IDLE;
            ps_cs_n    <= 1'b1;
            ps_sclk    <= 1'b1;
            ps_mosi    <= 1'b1;
            period_cnt <= '0;
            tmr        <= '0;
            connected  <= 1'b0;
            id         <= 8'hFF;
            any_button <= 1'b0;
            {up, down, left, right, start, select_, b_cross, b_circle, b_square, b_triangle, l1, r1, l2, r2} <= '0;
        end else begin
            if (period_cnt != '0) period_cnt <= period_cnt - 1'b1;
            case (state)
                IDLE: begin
                    ps_cs_n <= 1'b1;
                    ps_sclk <= 1'b1;
                    if (period_cnt == '0) begin
                        period_cnt <= PERIOD[$bits(period_cnt)-1:0];
                        ps_cs_n    <= 1'b0;
                        byten      <= 4'd0;
                        tmr        <= GAP[$bits(tmr)-1:0];
                        state      <= SELECT_WAIT;
                    end
                end
                SELECT_WAIT, BYTE_GAP: begin              // pause apres CS ou entre octets
                    if (tmr != '0) tmr <= tmr - 1'b1;
                    else begin
                        tx    <= next_tx;
                        bitn  <= 3'd0;
                        state <= BIT_LOW;
                        tmr   <= HALF[$bits(tmr)-1:0];
                        ps_sclk <= 1'b0;
                        ps_mosi <= next_tx[0];               // bit 0
                    end
                end
                BIT_LOW: begin                            // SCLK a 0, donnee posee
                    if (tmr != '0) tmr <= tmr - 1'b1;
                    else begin
                        ps_sclk <= 1'b1;                  // front montant : lecture
                        rx      <= {miso_s[1], rx[7:1]};
                        tmr     <= HALF[$bits(tmr)-1:0];
                        state   <= BIT_HIGH;
                    end
                end
                BIT_HIGH: begin
                    if (tmr != '0) tmr <= tmr - 1'b1;
                    else if (bitn != 3'd7) begin
                        bitn    <= bitn + 3'd1;
                        ps_sclk <= 1'b0;                  // front descendant : bit suivant
                        ps_mosi <= tx[bitn + 3'd1];
                        tmr     <= HALF[$bits(tmr)-1:0];
                        state   <= BIT_LOW;
                    end else begin
                        resp[byten] <= rx;
                        ps_mosi     <= 1'b1;
                        if (byten == 4'(NBYTES-1)) begin
                            state <= DONE;
                        end else begin
                            byten <= byten + 4'd1;
                            tmr   <= GAP[$bits(tmr)-1:0];
                            state <= BYTE_GAP;
                        end
                    end
                end
                DONE: begin
                    ps_cs_n    <= 1'b1;
                    state      <= IDLE;
                    id         <= resp[1];
                    any_button <= (resp[1] != 8'hFF) && ((resp[3] & resp[4]) != 8'hFF);
                    // Une manette absente laisse DAT a 1 : identifiant FF. On n'exige pas
                    // le 5A ni un identifiant precis, pour accepter les manettes compatibles.
                    if (resp[1] != 8'hFF && resp[1] != 8'h00) begin
                        connected <= 1'b1;
                        select_   <= ~resp[3][0];
                        start     <= ~resp[3][3];
                        // stick gauche seulement en mode analogique (identifiant 73)
                        up        <= ~resp[3][4] | (resp[1] == 8'h73 && resp[8] < 8'h40);
                        right     <= ~resp[3][5] | (resp[1] == 8'h73 && resp[7] > 8'hC0);
                        down      <= ~resp[3][6] | (resp[1] == 8'h73 && resp[8] > 8'hC0);
                        left      <= ~resp[3][7] | (resp[1] == 8'h73 && resp[7] < 8'h40);
                        l2        <= ~resp[4][0];
                        r2        <= ~resp[4][1];
                        l1        <= ~resp[4][2];
                        r1        <= ~resp[4][3];
                        b_triangle  <= ~resp[4][4];
                        b_circle    <= ~resp[4][5];
                        b_cross     <= ~resp[4][6];
                        b_square    <= ~resp[4][7];
                    end else begin
                        connected <= 1'b0;
                        {up, down, left, right, start, select_, b_cross, b_circle, b_square, b_triangle, l1, r1, l2, r2} <= '0;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
