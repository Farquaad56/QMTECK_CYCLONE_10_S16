// Maitre SPI pour carte SD (mode 0 : SCK au repos a 0, donnee lue sur le front montant).
//
// Un octet par commande : start (1 cycle) avec tx -> busy pendant 8 bits -> rx.
// Vitesse : demi-periode SCK = (div + 1) cycles d'horloge.
//   div = 31 a 24,6 MHz -> 384 kHz (initialisation, la carte exige <= 400 kHz)
//   div = 0             -> 12,3 MHz (lecture)
// MOSI change quand SCK descend ; MISO est lu juste avant la descente de SCK,
// donc une demi-periode entiere apres que la carte l'a pose (marge maximale).
module sd_spi (
    input  logic       clk,
    input  logic       reset,
    input  logic [7:0] div,
    input  logic       start,
    input  logic [7:0] tx,
    output logic       busy,
    output logic [7:0] rx,
    // broches
    output logic       sd_sck,
    output logic       sd_mosi,
    input  logic       sd_miso
);
    logic [7:0] cnt;
    logic [7:0] sh;
    logic [2:0] bitn;
    logic       high;           // 1 = demi-periode SCK haute en cours

    always_ff @(posedge clk) begin
        if (reset) begin
            busy    <= 1'b0;
            sd_sck  <= 1'b0;
            sd_mosi <= 1'b1;
            high    <= 1'b0;
        end else if (!busy) begin
            sd_sck <= 1'b0;
            if (start) begin
                busy    <= 1'b1;
                sh      <= {tx[6:0], 1'b0};
                sd_mosi <= tx[7];
                bitn    <= 3'd0;
                cnt     <= div;
                high    <= 1'b0;
            end
        end else if (cnt != 8'd0) begin
            cnt <= cnt - 8'd1;
        end else begin
            cnt <= div;
            if (!high) begin                    // fin de la demi-periode basse : SCK monte
                sd_sck <= 1'b1;
                high   <= 1'b1;
            end else begin                      // fin de la demi-periode haute : lecture, SCK descend
                sd_sck <= 1'b0;
                high   <= 1'b0;
                rx     <= {rx[6:0], sd_miso};
                if (bitn == 3'd7) begin
                    busy    <= 1'b0;
                    sd_mosi <= 1'b1;
                end else begin
                    bitn    <= bitn + 3'd1;
                    sd_mosi <= sh[7];
                    sh      <= {sh[6:0], 1'b0};
                end
            end
        end
    end
endmodule
