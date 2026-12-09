// Enveloppe de simulation : rtl/s16_system.sv + bus de données SDRAM à trois états.
// Le modèle de SDRAM est celui de JTFRAME (core/modules/jtframe/verilator/sdram.cpp),
// appelé depuis sim_main.cpp ; il pilote sdr_dq_in quand sdr_dq_drv vaut 1.
module sim_s16 (
    input             clk48,
    input             clk24,
    input             rst_req,
    input             pll_locked,       // à 0 au démarrage : seul pll_locked remet à zéro jtframe_board (et lance l init SDRAM)
    // chargement
    input             ioctl_rom,
    input      [25:0] ioctl_addr,
    input       [7:0] ioctl_dout,
    input             ioctl_wr,
    output            dwnld_busy,
    // commandes
    input      [15:0] joy1, joy2,
    input       [3:0] start_btn, coin_btn,
    input             service,
    input      [31:0] dipsw,
    // image et son
    output      [4:0] vid_r, vid_g, vid_b,
    output            LHBL, LVBL, HS, VS, pxl_cen,
    output signed [15:0] audio_l, audio_r,
    output            audio_sample,
    // SDRAM
    output     [12:0] SDRAM_A,
    output      [1:0] SDRAM_BA,
    output            SDRAM_DQML, SDRAM_DQMH,
    output            SDRAM_nWE, SDRAM_nCAS, SDRAM_nRAS, SDRAM_nCS, SDRAM_CKE,
    output     [15:0] sdr_dq_out,       // valeur du bus (données écrites par le contrôleur)
    input      [15:0] sdr_dq_in,
    input             sdr_dq_drv,
    output     [23:1] dbg_a,         // bus d adresse du 68000 principal (diagnostic)
    output     [15:0] dbg_din, dbg_rom,
    output      [7:0] dbg_flags,
    output      [1:0] dbg_sdr,         // {rst, init} du contrôleur SDRAM
    // menu (SIM_MENU seulement) : boutons, état
    input      [15:0] menu_btn,
    output            menu_reset_o,      // 1 = le menu tient le jeu (chargement)
    output            menu_osd_o         // 1 = menu affiché ou jeu en pause
);

wire [15:0] SDRAM_DQ;
assign SDRAM_DQ   = sdr_dq_drv ? sdr_dq_in : 16'hzzzz;
// Sous Verilator, jtframe_sdram64 sort les données écrites sur son port
// sdram_din (jtframe_board ne le relie pas) : lecture hiérarchique.
assign sdr_dq_out = u_sys.u_board.u_sdram.din;
assign dbg_a      = u_sys.u_game.u_game.u_main.A;
assign dbg_din    = u_sys.u_game.u_game.u_main.cpu_din;
assign dbg_rom    = u_sys.u_game.u_game.u_main.rom_data;
assign dbg_sdr    = { u_sys.u_board.u_sdram.u_sdram.rst, u_sys.u_board.u_sdram.u_sdram.init };
assign dbg_flags  = { 1'b0, u_sys.u_game.u_game.u_main.rom_ok, u_sys.u_game.u_game.u_main.rom_cs, u_sys.u_game.u_game.u_main.dec_en, u_sys.u_game.u_game.u_main.fd1089_en, u_sys.u_game.u_game.u_main.fd1094_en, u_sys.u_game.u_game.u_main.ASn, u_sys.u_game.u_game.u_main.DTACKn };

// ---------------------------------------------------------------- chargement
wire        sys_ioctl_rom, sys_ioctl_wr, sys_osd;
wire [25:0] sys_ioctl_addr;
wire  [7:0] sys_ioctl_dout;
wire [31:0] sys_dipsw;

`ifdef SIM_MENU
// Chemin complet : carte SD (image +img=...) -> menu PicoRV32 -> s16_loader -> JTFRAME,
// comme rtl/s16_top.sv (le menu tourne sur clk24). Les ports ioctl_* et dipsw du banc
// ne servent pas ici.
wire        sd_cs_n, sd_sck, sd_mosi, sd_miso;
wire [26:0] dn_addr;
wire  [7:0] dn_data;
wire        dn_wr, dn_wait, core_reset, osd_visible, core_pause, cpu_trap;
wire [31:0] core_dip;
reg         menu_rst = 1'b1;
always @(posedge clk24) menu_rst <= ~pll_locked;

menu_system #(.CLK_HZ(25_173_611),
`ifdef S16B
    .CORE_ID(32'h1600_016B)
`else
    .CORE_ID(32'h1600_016A)
`endif
) u_menu (
    .clk(clk24), .reset(menu_rst),
    .sd_cs_n(sd_cs_n), .sd_sck(sd_sck), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
    .buttons({16'd0, menu_btn}),
    .dn_addr(dn_addr), .dn_data(dn_data), .dn_wr(dn_wr), .dn_wait(dn_wait),
    .core_reset(core_reset), .osd_visible(osd_visible), .core_pause(core_pause),
    .core_cfg(), .core_dip(core_dip), .led(),
    .osd_we(), .osd_addr(), .osd_data(), .cpu_trap(cpu_trap));

sd_card_model #(.IMAGE("")) u_card (.cs_n(sd_cs_n), .sck(sd_sck), .mosi(sd_mosi), .miso(sd_miso));
string img;
initial begin
    if ($value$plusargs("img=%s", img)) begin
        u_card.fd = $fopen(img, "rb");
        if (u_card.fd == 0) begin $display("ERREUR : image %s introuvable", img); $finish; end
        $display("Carte SD simulée : %s", img);
    end else begin
        $display("ERREUR : donner +img=sim/out/sd_s16.img"); $finish;
    end
end

s16_loader u_loader (
    .clk48(clk48), .loading(core_reset),
    .dn_addr(dn_addr), .dn_data(dn_data), .dn_wr(dn_wr), .dn_wait(dn_wait),
    .ioctl_rom(sys_ioctl_rom), .ioctl_addr(sys_ioctl_addr),
    .ioctl_dout(sys_ioctl_dout), .ioctl_wr(sys_ioctl_wr));

reg [31:0] dip48;
reg        osd48;
always @(posedge clk48) begin dip48 <= core_dip; osd48 <= osd_visible | core_pause; end
assign sys_dipsw    = dip48;
assign sys_osd      = osd48;
assign menu_reset_o = core_reset;
assign menu_osd_o   = osd_visible | core_pause;

// suivi : octets reçus, fin du chargement, plantage du processeur
integer nbytes = 0;
reg     old_reset = 1'b0, old_trap = 1'b0;
always @(posedge clk48) begin
    if (sys_ioctl_wr) nbytes <= nbytes + 1;
    old_reset <= core_reset;
    old_trap  <= cpu_trap;
    if (core_reset && !old_reset) $display("menu : jeu en reset (chargement)");
    if (!core_reset && old_reset) $display("menu : jeu lancé, %0d octets reçus, DIP %08x", nbytes, core_dip);
    if (cpu_trap && !old_trap) $display("ERREUR : le processeur du menu s'est arrêté (trap)");
end
`else
assign sys_ioctl_rom  = ioctl_rom;
assign sys_ioctl_addr = ioctl_addr;
assign sys_ioctl_dout = ioctl_dout;
assign sys_ioctl_wr   = ioctl_wr;
assign sys_dipsw      = dipsw;
assign sys_osd        = 1'b0;
assign menu_reset_o   = 1'b0;
assign menu_osd_o     = 1'b0;
`endif

s16_system u_sys(
    .clk48        ( clk48        ),
    .clk24        ( clk24        ),
    .pll_locked   ( pll_locked   ),
    .rst_req      ( rst_req      ),
    .osd_shown    ( sys_osd      ),
    .ioctl_rom    ( sys_ioctl_rom    ),
    .ioctl_addr   ( sys_ioctl_addr   ),
    .ioctl_dout   ( sys_ioctl_dout   ),
    .ioctl_wr     ( sys_ioctl_wr     ),
    .dwnld_busy   ( dwnld_busy   ),
    .joy1         ( joy1         ),
    .joy2         ( joy2         ),
    .start_btn    ( start_btn    ),
    .coin_btn     ( coin_btn     ),
    .service      ( service      ),
    .dipsw        ( sys_dipsw        ),
    .vid_r        ( vid_r        ),
    .vid_g        ( vid_g        ),
    .vid_b        ( vid_b        ),
    .LHBL         ( LHBL         ),
    .LVBL         ( LVBL         ),
    .HS           ( HS           ),
    .VS           ( VS           ),
    .pxl_cen      ( pxl_cen      ),
    .pxl2_cen     (              ),
    .audio_l      ( audio_l      ),
    .audio_r      ( audio_r      ),
    .audio_sample ( audio_sample ),
    .led          (              ),
    .SDRAM_DQ     ( SDRAM_DQ     ),
    .SDRAM_A      ( SDRAM_A      ),
    .SDRAM_DQML   ( SDRAM_DQML   ),
    .SDRAM_DQMH   ( SDRAM_DQMH   ),
    .SDRAM_nWE    ( SDRAM_nWE    ),
    .SDRAM_nCAS   ( SDRAM_nCAS   ),
    .SDRAM_nRAS   ( SDRAM_nRAS   ),
    .SDRAM_nCS    ( SDRAM_nCS    ),
    .SDRAM_BA     ( SDRAM_BA     ),
    .SDRAM_CKE    ( SDRAM_CKE    )
);

endmodule
