// FPGA_S16 - Sega System 16A / 16B, partie commune au FPGA et à la simulation.
//
// Reprend la structure de la cible MiST de JTFRAME (jtframe_mist.sv et
// jtframe_mist_top.sv) sans ce qui est propre au MiST (user_io, OSD, VGA, SPI) :
//   - jtframe_board : contrôleur SDRAM 4 banques, entrées, DIP, pixel cen, son ;
//   - le module de jeu généré (`GAMETOP = jts16_game_sdram ou jts16b_game_sdram),
//     instancié par jtframe_game_instance.v comme sur toutes les cibles JTFRAME.
// Le chargement de la ROM passe par le bus ioctl (octet par octet, en-tête de 32 octets
// compris), piloté par le menu sur la carte et par le banc de test en simulation.
// Le cœur (core/) n'est pas modifié ; les macros viennent de rtl/gen/<cœur>/.
//
// Horloges : clk48 = 50,3496 MHz (cœur + SDRAM), clk24 = clk48 / 2 en phase.

module s16_system (
    input              clk48,
    input              clk24,
    input              pll_locked,
    input              rst_req,         // reset demandé (bouton, menu)
    input              osd_shown,       // 1 = menu ouvert : jeu en pause (jtframe_dip)

    // Chargement de la ROM (.rom de JTFRAME)
    input              ioctl_rom,       // 1 pendant le chargement
    input       [25:0] ioctl_addr,
    input        [7:0] ioctl_dout,
    input              ioctl_wr,
    output             dwnld_busy,

    // Commandes, actives à 1, disposition MiST :
    // 0 droite, 1 gauche, 2 bas, 3 haut, 4.. boutons 1 à 5
    input       [15:0] joy1, joy2,
    input        [3:0] start_btn,       // START joueur 1..4
    input        [3:0] coin_btn,        // pièce joueur 1..4
    input              service,
    input       [31:0] dipsw,           // DIP du jeu (valeurs du .mra)

    // Image (5 bits par couleur, cadence pxl_cen)
    output       [4:0] vid_r, vid_g, vid_b,
    output             LHBL, LVBL, HS, VS,
    output             pxl_cen, pxl2_cen,

    // Son
    output signed [15:0] audio_l, audio_r,
    output             audio_sample,

    output             led,

    // SDRAM
    inout       [15:0] SDRAM_DQ,
    output      [12:0] SDRAM_A,
    output             SDRAM_DQML,
    output             SDRAM_DQMH,
    output             SDRAM_nWE,
    output             SDRAM_nCAS,
    output             SDRAM_nRAS,
    output             SDRAM_nCS,
    output       [1:0] SDRAM_BA,
    output             SDRAM_CKE
);

localparam SDRAMW = 22;             // 4 M mots de 16 bits par banque (32 Mo)
localparam COLORW = `JTFRAME_COLORW;

`ifdef JTFRAME_DIPBASE
localparam DIPBASE = `JTFRAME_DIPBASE;
`else
localparam DIPBASE = 16;
`endif

// Horloges et resets, comme jtframe_mist_clocks.v (pas de clk96 utile ici)
wire clk_sys = clk48, clk_rom = clk48, clk96 = clk48, clk_pico = clk48;
wire rst, rst_n, game_rst, game_rst_n;
wire rst96, rst48, rst24;
reg  ph24_l = 0;
wire ph24 = ph24_l;
always @(posedge clk24) ph24_l <= ~ph24_l;

jtframe_rst_sync u_reset96(.rst(game_rst), .clk(clk96), .rst_sync(rst96));
jtframe_rst_sync u_reset48(.rst(game_rst), .clk(clk48), .rst_sync(rst48));
jtframe_rst_sync u_reset24(.rst(game_rst), .clk(clk24), .rst_sync(rst24));

// Réglages « OSD » : tout à zéro sauf les DIP, placés comme sur MiST
wire [63:0] status = { 32'd0, dipsw[31-DIPBASE:0], {DIPBASE{1'b0}} };
reg  [63:0] board_status;
always @* begin
    board_status = { {64-DIPBASE{1'b0}}, status[DIPBASE-1:0] };
    board_status[33:32] = status[7:6];
end

// ROM download
wire [ 7:0] ioctl_din;
wire        ioctl_ram  = 1'b0;
wire        ioctl_cart = 1'b0;
wire [ 7:0] ioctl_merged;

wire [SDRAMW-1:0] prog_addr;
wire [15:0] prog_data;
wire [ 1:0] prog_mask, prog_ba;
wire        prog_we, prog_rd, prog_rdy, prog_ack, prog_dst, prog_dok;

// Accès SDRAM du jeu
wire [SDRAMW-1:0] ba0_addr, ba1_addr, ba2_addr, ba3_addr;
wire [ 3:0] ba_rd, ba_rdy, ba_ack, ba_dst, ba_dok, ba_wr;
wire [15:0] ba0_din, ba1_din, ba2_din, ba3_din;
wire [ 1:0] ba0_dsn, ba1_dsn, ba2_dsn, ba3_dsn;
wire [15:0] sdram_dout;

// Vidéo
wire [COLORW-1:0] red, green, blue;     // sorties du jeu
wire hs, vs;
assign vid_r = red; assign vid_g = green; assign vid_b = blue;
assign HS = hs; assign VS = vs;

// Son
wire [ 5:0] snd_en, snd_vu;
wire [ 7:0] snd_vol;
wire        snd_peak, sample;
wire signed [15:0] snd_left, snd_right;    // sorties du jeu
assign audio_sample = sample;

// Entrées vers le jeu
wire [9:0] game_joy1, game_joy2, game_joy3, game_joy4;
wire [3:0] game_coin, game_start;
wire       game_service, game_tilt;
wire [1:0] dial_x, dial_y;
wire [15:0] joyana_l1 = 0, joyana_l2 = 0, joyana_l3 = 0, joyana_l4 = 0,
            joyana_r1 = 0, joyana_r2 = 0, joyana_r3 = 0, joyana_r4 = 0;
wire [ 7:0] paddle_1, paddle_2, paddle_3 = 0, paddle_4 = 0;
wire [15:0] mouse_1p, mouse_2p;
wire [ 1:0] mouse_strobe;
wire [ 8:0] gun_1p_x, gun_1p_y, gun_2p_x, gun_2p_y;

// Réglages et mise au point
wire [ 7:0] debug_bus, debug_view, st_addr, st_dout;
wire [ 3:0] gfx_en;
wire [ 1:0] dip_fxlevel;
wire        dip_pause, dip_flip, dip_test;
wire [ 1:0] rotate;
wire        rot_osdonly;
wire [17:0] core_mod = 18'd0;
wire [ 7:0] game_vol = 8'd0;
wire [3*COLORW-1:0] base_rgb;
wire        base_lhbl, base_lvbl, base_hs, base_vs;

`ifdef SIMULATION
wire sim_hb, sim_vb, sim_pxl_clk, sim_pxl_cen, sim_dwnld_busy;
`endif

`ifndef JTFRAME_STEREO
assign snd_right = snd_left;
`endif

jtframe_board #(
    .BUTTONS               ( `JTFRAME_BUTTONS ),
    .GAME_INPUTS_ACTIVE_LOW( 1'b1            ),
    .COLORW                ( COLORW          ),
    .VIDEO_WIDTH           ( `JTFRAME_WIDTH  ),
    .VIDEO_HEIGHT          ( `JTFRAME_HEIGHT ),
    .SDRAMW                ( SDRAMW          ),
    .MISTER                ( 0               ),
    .XOR_ROT               ( 1'b1            )
) u_board(
    .rst            ( rst             ),
    .rst_n          ( rst_n           ),
    .capture_pause  ( 1'b0            ),
    .game_rst       ( game_rst        ),
    .game_rst_n     ( game_rst_n      ),
    .rst_req        ( rst_req         ),
    .sdram_init     (                 ),
    .pll_locked     ( pll_locked      ),
    .ph24           ( ph24            ),
    .ioctl_ram      ( ioctl_ram       ),
    .ioctl_cart     ( ioctl_cart      ),
    .dwnld_busy     ( dwnld_busy      ),

    .clk_sys        ( clk_sys         ),
    .clk_rom        ( clk_rom         ),
    .clk_dq         ( clk_rom         ),
    .clk_pico       ( clk_pico        ),
    .game_vol       ( game_vol        ),
    .core_mod       ( core_mod        ),
    .vertical       (                 ),
    .black_frame    (                 ),
    // Son
    .snd_lin        ( snd_left        ),
    .snd_rin        ( snd_right       ),
    .snd_lout       ( audio_l         ),
    .snd_rout       ( audio_r         ),
    .snd_sample     ( sample          ),
    .snd_en         ( snd_en          ),
    .snd_vu         ( snd_vu          ),
    .snd_vol        ( snd_vol         ),
    .snd_peak       ( snd_peak        ),
    // Commandes
    .ps2_kbd_clk    ( 1'b1            ),
    .ps2_kbd_data   ( 1'b1            ),
    .board_joystick1( joy1            ),
    .board_joystick2( joy2            ),
    .board_joystick3( 16'd0           ),
    .board_joystick4( 16'd0           ),
    .cab_active     ( 1'b0            ),
    .cab_inputs     ( 21'd0           ),
    .cab_dump_pause ( 1'b0            ),
    .joy_aux_en     ( 1'b0            ),
    .joyana_l1      ( joyana_l1       ),
    .joyana_r1      ( joyana_r1       ),
    .joyana_l2      ( joyana_l2       ),
    .joyana_r2      ( joyana_r2       ),
    .board_start    ( start_btn       ),
    .board_coin     ( coin_btn        ),
    .game_joystick1 ( game_joy1       ),
    .game_joystick2 ( game_joy2       ),
    .game_joystick3 ( game_joy3       ),
    .game_joystick4 ( game_joy4       ),
    .game_coin      ( game_coin       ),
    .game_start     ( game_start      ),
    .game_service   ( game_service    ),
    .game_tilt      ( game_tilt       ),
    .dial_x         ( dial_x          ),
    .dial_y         ( dial_y          ),
    .spinner_1      ( 9'd0            ),
    .spinner_2      ( 9'd0            ),
    .bd_mouse_dx    ( 9'd0            ),
    .bd_mouse_dy    ( 9'd0            ),
    .bd_mouse_st    ( 1'b0            ),
    .bd_mouse_f     ( 8'd0            ),
    .bd_mouse_idx   ( 1'b0            ),
    .board_paddle_1 ( 8'd0            ),
    .board_paddle_2 ( 8'd0            ),
    .game_paddle_1  ( paddle_1        ),
    .game_paddle_2  ( paddle_2        ),
    .mouse_1p       ( mouse_1p        ),
    .mouse_2p       ( mouse_2p        ),
    .mouse_strobe   ( mouse_strobe    ),
    .gun_1p_x       ( gun_1p_x        ),
    .gun_1p_y       ( gun_1p_y        ),
    .gun_2p_x       ( gun_2p_x        ),
    .gun_2p_y       ( gun_2p_y        ),
    .lightgun_en    (                 ),
    // DIP et réglages
    .status         ( board_status    ),
    .dipsw          ( dipsw[23:0]     ),
    .dip_test       ( dip_test        ),
    .dip_pause      ( dip_pause       ),
    .dip_flip       ( dip_flip        ),
    .dip_fxlevel    ( dip_fxlevel     ),
    .timestamp      ( 32'd0           ),
    .rotate         ( rotate          ),
    .rot_osdonly    ( rot_osdonly     ),
    .osd_shown      ( osd_shown       ),
    .led            ( led             ),
    .uart_rx        ( 1'b1            ),
    .uart_tx        (                 ),
    // SDRAM, côté jeu
    .ba0_addr   ( ba0_addr      ),
    .ba1_addr   ( ba1_addr      ),
    .ba2_addr   ( ba2_addr      ),
    .ba3_addr   ( ba3_addr      ),
    .ba_rd      ( ba_rd         ),
    .ba_wr      ( ba_wr         ),
    .ba_dst     ( ba_dst        ),
    .ba_dok     ( ba_dok        ),
    .ba_rdy     ( ba_rdy        ),
    .ba_ack     ( ba_ack        ),
    .ba0_din    ( ba0_din       ),
    .ba0_dsn    ( ba0_dsn       ),
    .ba1_din    ( ba1_din       ),
    .ba1_dsn    ( ba1_dsn       ),
    .ba2_din    ( ba2_din       ),
    .ba2_dsn    ( ba2_dsn       ),
    .ba3_din    ( ba3_din       ),
    .ba3_dsn    ( ba3_dsn       ),
    // Chargement
    .prog_addr  ( prog_addr     ),
    .prog_ba    ( prog_ba       ),
    .prog_rd    ( prog_rd       ),
    .prog_we    ( prog_we       ),
    .prog_data  ( prog_data     ),
    .prog_dsn   ( prog_mask     ),
    .prog_rdy   ( prog_rdy      ),
    .prog_dst   ( prog_dst      ),
    .prog_dok   ( prog_dok      ),
    .prog_ack   ( prog_ack      ),
    // Broches SDRAM
    .SDRAM_DQ   ( SDRAM_DQ      ),
    .SDRAM_A    ( SDRAM_A       ),
    .SDRAM_DQML ( SDRAM_DQML    ),
    .SDRAM_DQMH ( SDRAM_DQMH    ),
    .SDRAM_nWE  ( SDRAM_nWE     ),
    .SDRAM_nCAS ( SDRAM_nCAS    ),
    .SDRAM_nRAS ( SDRAM_nRAS    ),
    .SDRAM_nCS  ( SDRAM_nCS     ),
    .SDRAM_BA   ( SDRAM_BA      ),
    .SDRAM_CKE  ( SDRAM_CKE     ),
    .sdram_dout ( sdram_dout    ),
    // Triche (non utilisée)
    .cheat      ( 32'd0             ),
    .prog_cheat ( 1'b0              ),
    .prog_lock  ( 1'b0              ),
    .ioctl_wr   ( ioctl_wr          ),
    .ioctl_dout ( ioctl_dout        ),
    .ioctl_addr ( ioctl_addr[12:0]  ),
    .st_addr    ( st_addr           ),
    .st_dout    ( st_dout           ),
    .target_info( 8'd0              ),
    .ioctl_din      ( ioctl_din       ),
    .ioctl_merged   ( ioctl_merged    ),
    .osd_rotate     ( rotate          ),
    // Vidéo
    .game_r         ( red             ),
    .game_g         ( green           ),
    .game_b         ( blue            ),
    .LHBL           ( LHBL            ),
    .LVBL           ( LVBL            ),
    .hs             ( hs              ),
    .vs             ( vs              ),
    .pxl_cen        ( pxl_cen         ),
    .pxl2_cen       ( pxl2_cen        ),
    .base_rgb       ( base_rgb        ),
    .base_lhbl      ( base_lhbl       ),
    .base_lvbl      ( base_lvbl       ),
    .base_hs        ( base_hs         ),
    .base_vs        ( base_vs         ),
    .gfx_en         ( gfx_en          ),
    .debug_bus      ( debug_bus       ),
    .debug_view     ( debug_view      ),
    .hdmi_arx       (                 ),
    .hdmi_ary       (                 )
);

// Le jeu lui-même, instancié comme sur toutes les cibles JTFRAME
`include "jtframe_game_instance.v"

endmodule

// ============================================================================
// Pont entre le bus de téléchargement du menu (clk24) et le bus ioctl de JTFRAME (clk48).
// clk24 vient de la même PLL que clk48 (moitié, en phase) : les passages sont synchrones.
// Chaque impulsion dn_wr (un cycle clk24, donc deux cycles clk48) donne une seule
// écriture ioctl. JTFRAME n'a pas de contrôle de flux sur ce bus : dn_wait tient le menu
// HOLD cycles clk48 après chaque octet (8 suffisent en simulation, voir sim/sim_main.cpp).
// Le menu tient le jeu en reset (loading = 1) pendant tout le chargement : c'est ioctl_rom.
module s16_loader #(parameter int HOLD = 16) (
    input              clk48,
    input              loading,        // menu : coeur en reset (chargement)
    input       [26:0] dn_addr,
    input        [7:0] dn_data,
    input              dn_wr,
    output reg         dn_wait,
    output reg         ioctl_rom,
    output reg  [25:0] ioctl_addr,
    output reg   [7:0] ioctl_dout,
    output reg         ioctl_wr
);
    reg       wr_l;
    reg [4:0] hold;

    always @(posedge clk48) begin
        wr_l      <= dn_wr;
        ioctl_wr  <= 1'b0;
        ioctl_rom <= loading;
        if (dn_wr && !wr_l) begin
            ioctl_addr <= dn_addr[25:0];
            ioctl_dout <= dn_data;
            ioctl_wr   <= 1'b1;
            hold       <= 5'(HOLD);
        end else if (hold != 0)
            hold <= hold - 5'd1;
        dn_wait <= (hold > 5'd1) || (dn_wr && !wr_l);
    end
endmodule
