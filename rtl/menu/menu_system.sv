// Systeme du menu : petit processeur RISC-V (PicoRV32) qui lit la carte SD, affiche la
// liste des ROM en surimpression sur l'HDMI et envoie la ROM choisie au coeur de jeu.
//
// Le coeur recoit la ROM par le meme bus de telechargement que sur MiSTer
// (dn_addr / dn_data / dn_wr) : ce module est donc reutilisable tel quel pour d'autres
// coeurs (CPS1 plus tard, avec une SDRAM derriere dn_wait).
//
// Plan memoire du processeur (voir aussi firmware/hw.h) :
//   0000_0000 - 0000_7FFF  RAM 32 Ko (programme + donnees), initialisee par firmware/fw*.hex
//   1000_0000              SPI_DATA  E : envoie un octet   L : dernier octet recu
//   1000_0004              SPI_CTRL  b0 = CS (1 = carte selectionnee), b15..8 = diviseur SCK
//   1000_0008              SPI_XFER  L : envoie 0xFF et rend l'octet recu (lecture rapide)
//   1000_0010              INPUT     L : boutons (voir firmware/hw.h)
//   1000_0014              CLK_HZ    L : frequence de clk_sys
//   1000_0020              DN_ADDR   E : adresse de telechargement
//   1000_0024              DN_DATA   E : ecrit un octet a DN_ADDR puis DN_ADDR + 1
//   1000_0028              SYS_CTRL  b0 = coeur en reset, b1 = menu visible, b2 = pause
//   1000_002C              CORE_CFG  32 bits libres vers le coeur (variantes, options...)
//   1000_0030              LEDS      b0 = LED de la carte
//   1000_0034              CORE_DIP  32 bits vers le coeur (DIP du jeu, FPGA_S16)
//   1000_0038              CORE_ID   L : identifiant du coeur (parametre CORE_ID, FPGA_S16)
//   2000_0000 - 2000_1FFF  ecran texte : un mot de 32 bits par case (adresse = (ligne*64+col)*4)
module menu_system #(
    parameter int CLK_HZ  = 24_615_000,
    parameter int CORE_ID = 0
) (
    input  logic        clk,
    input  logic        reset,

    // carte SD (mode SPI)
    output logic        sd_cs_n,
    output logic        sd_sck,
    output logic        sd_mosi,
    input  logic        sd_miso,

    // boutons (deja synchronises sur clk), voir firmware/hw.h pour l'ordre
    input  logic [31:0] buttons,

    // bus de telechargement vers le coeur
    output logic [26:0] dn_addr,
    output logic [7:0]  dn_data,
    output logic        dn_wr,
    input  logic        dn_wait,      // 1 = le coeur n'est pas pret (SDRAM), 0 sinon

    // commandes
    output logic        core_reset,
    output logic        osd_visible,
    output logic        core_pause,
    output logic [31:0] core_cfg,
    output logic [31:0] core_dip,
    output logic        led,

    // ecran texte
    output logic        osd_we,
    output logic [10:0] osd_addr,
    output logic [10:0] osd_data,

    output logic        cpu_trap
);
    // ================================================================ processeur
    logic        mem_valid, mem_instr, mem_ready;
    logic [31:0] mem_addr, mem_wdata, mem_rdata;
    logic [3:0]  mem_wstrb;

    picorv32 #(
        .ENABLE_COUNTERS     (1),
        .ENABLE_COUNTERS64   (0),
        .ENABLE_REGS_16_31   (1),
        .ENABLE_REGS_DUALPORT(1),
        .BARREL_SHIFTER      (1),
        .COMPRESSED_ISA      (1),
        .ENABLE_MUL          (1),
        .ENABLE_DIV          (1),
        .ENABLE_IRQ          (0),
        .CATCH_MISALIGN      (1),
        .CATCH_ILLINSN       (1),
        .PROGADDR_RESET      (32'h0000_0000),
        .STACKADDR           (32'h0000_8000)
    ) u_cpu (
        .clk          (clk),
        .resetn       (~reset),
        .trap         (cpu_trap),
        .mem_valid    (mem_valid),
        .mem_instr    (mem_instr),
        .mem_ready    (mem_ready),
        .mem_addr     (mem_addr),
        .mem_wdata    (mem_wdata),
        .mem_wstrb    (mem_wstrb),
        .mem_rdata    (mem_rdata),
        .mem_la_read  (),
        .mem_la_write (),
        .mem_la_addr  (),
        .mem_la_wdata (),
        .mem_la_wstrb (),
        .pcpi_valid   (),
        .pcpi_insn    (),
        .pcpi_rs1     (),
        .pcpi_rs2     (),
        .pcpi_wr      (1'b0),
        .pcpi_rd      (32'd0),
        .pcpi_wait    (1'b0),
        .pcpi_ready   (1'b0),
        .irq          (32'd0),
        .eoi          (),
        .trace_valid  (),
        .trace_data   ()
    );

    wire sel_ram = (mem_addr[31:28] == 4'h0);
    wire sel_io  = (mem_addr[31:28] == 4'h1);
    wire sel_osd = (mem_addr[31:28] == 4'h2);

    // ================================================================ RAM 32 Ko (4 voies d'octets)
    logic [7:0] ram0 [0:8191];
    logic [7:0] ram1 [0:8191];
    logic [7:0] ram2 [0:8191];
    logic [7:0] ram3 [0:8191];
    initial begin
        $readmemh("firmware/fw0.hex", ram0);   // chemin relatif au projet Quartus
        $readmemh("firmware/fw1.hex", ram1);   // chemin relatif au projet Quartus
        $readmemh("firmware/fw2.hex", ram2);   // chemin relatif au projet Quartus
        $readmemh("firmware/fw3.hex", ram3);   // chemin relatif au projet Quartus
    end

    wire [12:0] ram_a = mem_addr[14:2];
    wire        ram_go = mem_valid && sel_ram && !ram_ready;
    logic       ram_ready;
    logic [31:0] ram_q;

    always_ff @(posedge clk) begin
        if (ram_go && mem_wstrb[0]) ram0[ram_a] <= mem_wdata[7:0];
        if (ram_go && mem_wstrb[1]) ram1[ram_a] <= mem_wdata[15:8];
        if (ram_go && mem_wstrb[2]) ram2[ram_a] <= mem_wdata[23:16];
        if (ram_go && mem_wstrb[3]) ram3[ram_a] <= mem_wdata[31:24];
        ram_q <= {ram3[ram_a], ram2[ram_a], ram1[ram_a], ram0[ram_a]};
    end

    always_ff @(posedge clk)
        ram_ready <= reset ? 1'b0 : ram_go;

    // ================================================================ SPI carte SD
    logic       spi_start, spi_busy;
    logic [7:0] spi_tx, spi_rx;
    logic [7:0] spi_div;
    logic       spi_cs;

    sd_spi u_spi (
        .clk     (clk),
        .reset   (reset),
        .div     (spi_div),
        .start   (spi_start),
        .tx      (spi_tx),
        .busy    (spi_busy),
        .rx      (spi_rx),
        .sd_sck  (sd_sck),
        .sd_mosi (sd_mosi),
        .sd_miso (sd_miso)
    );
    assign sd_cs_n = ~spi_cs;

    // ================================================================ entrees/sorties
    wire [5:0] io_reg  = mem_addr[7:2];
    wire       io_wr   = |mem_wstrb;
    wire       io_go   = mem_valid && sel_io && !io_ready;
    logic      io_ready;
    logic [31:0] io_q;
    logic      xfer_pending;

    localparam logic [5:0] R_SPI_DATA = 6'h00, R_SPI_CTRL = 6'h01, R_SPI_XFER = 6'h02,
                           R_INPUT    = 6'h04, R_CLK_HZ   = 6'h05,
                           R_DN_ADDR  = 6'h08, R_DN_DATA  = 6'h09, R_SYS_CTRL = 6'h0A,
                           R_CORE_CFG = 6'h0B, R_LEDS     = 6'h0C,
                           R_CORE_DIP = 6'h0D, R_CORE_ID  = 6'h0E;

    // depart d'un octet SPI : ecriture de SPI_DATA ou lecture de SPI_XFER, carte libre
    always_comb begin
        spi_start = 1'b0;
        spi_tx    = mem_wdata[7:0];
        if (io_go && !spi_busy) begin
            if (io_reg == R_SPI_DATA && io_wr) spi_start = 1'b1;
            if (io_reg == R_SPI_XFER && !io_wr && !xfer_pending) begin
                spi_start = 1'b1;
                spi_tx    = 8'hFF;
            end
        end
    end

    always_ff @(posedge clk) begin
        io_ready <= 1'b0;
        dn_wr    <= 1'b0;
        // adresse suivante apres chaque octet ecrit (une ecriture de DN_ADDR reste prioritaire)
        if (dn_wr) dn_addr <= dn_addr + 27'd1;
        if (reset) begin
            spi_cs       <= 1'b0;
            spi_div      <= 8'd31;
            xfer_pending <= 1'b0;
            dn_addr      <= '0;
            core_reset   <= 1'b1;
            osd_visible  <= 1'b0;
            core_pause   <= 1'b0;
            core_cfg     <= '0;
            core_dip     <= '0;
            led          <= 1'b0;
        end else if (io_go) begin
            io_q <= 32'd0;
            case (io_reg)
                R_SPI_DATA:
                    if (!spi_busy) begin            // ecriture : part tout de suite ; lecture : attend la fin
                        io_q     <= {24'd0, spi_rx};
                        io_ready <= 1'b1;
                    end
                R_SPI_CTRL: begin
                    if (io_wr && !spi_busy) begin
                        spi_cs   <= mem_wdata[0];
                        spi_div  <= mem_wdata[15:8];
                        io_ready <= 1'b1;
                    end else if (!io_wr) begin
                        io_q     <= {16'd0, spi_div, 7'd0, spi_cs};
                        io_ready <= 1'b1;
                    end
                end
                R_SPI_XFER:
                    if (!io_wr) begin
                        if (!xfer_pending) begin
                            if (!spi_busy) xfer_pending <= 1'b1;
                        end else if (!spi_busy) begin
                            xfer_pending <= 1'b0;
                            io_q         <= {24'd0, spi_rx};
                            io_ready     <= 1'b1;
                        end
                    end else
                        io_ready <= 1'b1;
                R_INPUT: begin
                    io_q     <= buttons;
                    io_ready <= 1'b1;
                end
                R_CLK_HZ: begin
                    io_q     <= 32'(CLK_HZ);
                    io_ready <= 1'b1;
                end
                R_DN_ADDR: begin
                    if (io_wr) dn_addr <= mem_wdata[26:0];
                    io_q     <= {5'd0, dn_addr};
                    io_ready <= 1'b1;
                end
                R_DN_DATA:
                    if (!io_wr)
                        io_ready <= 1'b1;
                    else if (!dn_wait && !dn_wr) begin
                        dn_data  <= mem_wdata[7:0];
                        dn_wr    <= 1'b1;
                        io_ready <= 1'b1;
                    end
                R_SYS_CTRL: begin
                    if (io_wr) {core_pause, osd_visible, core_reset} <= mem_wdata[2:0];
                    io_q     <= {29'd0, core_pause, osd_visible, core_reset};
                    io_ready <= 1'b1;
                end
                R_CORE_CFG: begin
                    if (io_wr) core_cfg <= mem_wdata;
                    io_q     <= core_cfg;
                    io_ready <= 1'b1;
                end
                R_CORE_DIP: begin
                    if (io_wr) core_dip <= mem_wdata;
                    io_q     <= core_dip;
                    io_ready <= 1'b1;
                end
                R_CORE_ID: begin
                    io_q     <= 32'(CORE_ID);
                    io_ready <= 1'b1;
                end
                R_LEDS: begin
                    if (io_wr) led <= mem_wdata[0];
                    io_q     <= {31'd0, led};
                    io_ready <= 1'b1;
                end
                default:
                    io_ready <= 1'b1;
            endcase
        end
    end

    // ================================================================ ecran texte
    logic osd_ready;
    always_ff @(posedge clk) begin
        osd_ready <= 1'b0;
        osd_we    <= 1'b0;
        if (!reset && mem_valid && sel_osd && !osd_ready) begin
            osd_ready <= 1'b1;
            if (|mem_wstrb) begin
                osd_we   <= 1'b1;
                osd_addr <= mem_addr[12:2];
                osd_data <= mem_wdata[10:0];
            end
        end
    end

    // ================================================================ retour vers le processeur
    // adresse hors plan : on repond quand meme (lecture = 0) pour ne pas bloquer
    logic bad_ready;
    always_ff @(posedge clk)
        bad_ready <= !reset && mem_valid && !(sel_ram || sel_io || sel_osd) && !bad_ready;

    assign mem_ready = ram_ready | io_ready | osd_ready | bad_ready;
    assign mem_rdata = ram_ready ? ram_q : io_ready ? io_q : 32'd0;
endmodule
