// Modele de carte SD en mode SPI (simulation seulement), adossee a un fichier image.
// Repond a CMD0, CMD8, CMD55/ACMD41, CMD58 (SDHC), CMD16, CMD17 (lecture d'un secteur).
module sd_card_model #(parameter string IMAGE = "sim/sd_fat32.img") (
    input  logic cs_n,
    input  logic sck,
    input  logic mosi,
    output logic miso
);
    integer fd;
    initial begin
        if (IMAGE != "") fd = $fopen(IMAGE, "rb");
        if (IMAGE != "" && fd == 0) begin $display("ERREUR : image %s introuvable", IMAGE); $finish; end
    end

    byte unsigned q [0:4095];
    integer qh = 0, qt = 0;
    task automatic push(input byte unsigned b); q[qt % 4096] = b; qt++; endtask

    logic [7:0] in_sh, out_cur = 8'hFF;
    integer bitn = 0;
    byte unsigned cmd [0:5];
    integer cidx = 0;
    logic idle = 1, app = 0;
    integer acmd41_count = 0;
    integer reads = 0;
    logic dbg = 0;

    logic miso_r = 1'b1;
    assign miso = cs_n ? 1'b1 : miso_r;

    always @(posedge cs_n) begin qh = 0; qt = 0; bitn = 0; out_cur = 8'hFF; cidx = 0; miso_r = 1'b1; end

    task automatic do_cmd();
        integer c, i, ch;
        logic [31:0] arg;
        c = cmd[0] & 8'h3F;
        arg = {cmd[1], cmd[2], cmd[3], cmd[4]};
        if (dbg) $display("[%0.3f ms] SD CMD%0d arg=%h", $realtime / 1e6, c, arg);
        push(8'hFF);                                          // NCR
        if (app && c == 41) begin
            acmd41_count++;
            if (acmd41_count >= 3) idle = 0;
            push(idle ? 8'h01 : 8'h00);
        end else case (c)
            0:  begin idle = 1; acmd41_count = 0; push(8'h01); end
            8:  begin push(8'h01); push(0); push(0); push(8'h01); push(cmd[4]); end
            55: push(idle ? 8'h01 : 8'h00);
            58: begin push(8'h00); push(8'hC0); push(8'hFF); push(8'h80); push(8'h00); end
            16: push(8'h00);
            17: begin
                push(8'h00); push(8'hFF); push(8'hFF); push(8'hFE);
                void'($fseek(fd, arg * 512, 0));
                for (i = 0; i < 512; i++) begin ch = $fgetc(fd); push(ch[7:0]); end
                push(8'h12); push(8'h34);
                reads++;
            end
            default: push(8'h04);
        endcase
        app = (c == 55);
    endtask

    always @(posedge sck) if (!cs_n) begin
        in_sh = {in_sh[6:0], mosi};
        bitn++;
        if (bitn % 8 == 0) begin
            bitn = 0;
            if (cidx > 0 || in_sh[7:6] == 2'b01) begin
                cmd[cidx] = in_sh;
                cidx++;
                if (cidx == 6) begin cidx = 0; do_cmd(); end
            end
        end
    end
    // la carte change MISO sur le front descendant : au debut de chaque octet, octet suivant
    always @(negedge sck) if (!cs_n) begin
        if (bitn == 0) begin
            if (qh < qt) begin out_cur = q[qh % 4096]; qh++; end
            else out_cur = 8'hFF;
        end
        miso_r = out_cur[7 - bitn];
    end
endmodule
