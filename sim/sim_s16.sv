// Enveloppe de simulation : rtl/s16_system.sv + bus de données SDRAM à trois états.
// Le modèle de SDRAM est celui de JTFRAME (core/modules/jtframe/verilator/sdram.cpp),
// appelé depuis sim_main.cpp ; il pilote sdr_dq_in quand sdr_dq_drv vaut 1.
module sim_s16 (
    input             clk48,
    input             clk24,
    input             rst_req,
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
    input             sdr_dq_drv
);

wire [15:0] SDRAM_DQ;
assign SDRAM_DQ   = sdr_dq_drv ? sdr_dq_in : 16'hzzzz;
// Sous Verilator, jtframe_sdram64 sort les données écrites sur son port
// sdram_din (jtframe_board ne le relie pas) : lecture hiérarchique.
assign sdr_dq_out = u_sys.u_board.u_sdram.din;

s16_system u_sys(
    .clk48        ( clk48        ),
    .clk24        ( clk24        ),
    .pll_locked   ( 1'b1         ),
    .rst_req      ( rst_req      ),
    .ioctl_rom    ( ioctl_rom    ),
    .ioctl_addr   ( ioctl_addr   ),
    .ioctl_dout   ( ioctl_dout   ),
    .ioctl_wr     ( ioctl_wr     ),
    .dwnld_busy   ( dwnld_busy   ),
    .joy1         ( joy1         ),
    .joy2         ( joy2         ),
    .start_btn    ( start_btn    ),
    .coin_btn     ( coin_btn     ),
    .service      ( service      ),
    .dipsw        ( dipsw        ),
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
