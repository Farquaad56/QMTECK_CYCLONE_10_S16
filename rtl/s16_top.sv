// FPGA_S16 : Sega System 16A / 16B sur QMTECH Cyclone 10 Starter Kit V3 (10CL080YU484C8G)
//
//  - cœur jotego/jtcores s16 (16A) ou s16b (16B), non modifié (core/), avec son
//    enveloppe JTFRAME (rtl/s16_system.sv, commune avec la simulation) ;
//    une révision Quartus par cœur : FPGA_S16A et FPGA_S16B (macro S16B pour la seconde)
//  - ROM (.rom de JTFRAME, en-tête de 32 octets) chargées depuis la carte SD par le menu
//    PicoRV32 des projets Pac-Man / NES / SNES, dossier ARCADE, ARCADE/boot.rom au démarrage
//  - sortie HDMI 640x480 @ 60 Hz avec le son stéréo (hdl-util/hdmi), image 320x224 doublée
//  - deux manettes PS2 par le module Sipeed PMOD-2xDS2 sur J11
//
// Horloges :
//   sys_clk 50 MHz -> pll_s16  : clk48 = 50,347 MHz (cœur + SDRAM), clk24 = clk48 / 2 (menu)
//                  -> pll_hdmi : 25,2 MHz (pixel HDMI) et 126 MHz (sérialisation TMDS)
// SDRAM : horloge de la puce = clk48 en phase, sortie par une cellule DDIO (réglage de la
// cible MiST de JTFRAME : ni JTFRAME_SHIFT ni JTFRAME_180SHIFT, comme en simulation) ;
// données lues sur deux cycles, voir FPGA_S16.sdc.
module s16_top (
	input  logic       sys_clk,      // 50 MHz
	input  logic       sys_rst_n,    // bouton RESET (P4), actif bas : reset du jeu
	input  logic       key_1,        // bouton KEY1 (P3), actif bas : START 1 (et menu)
	output logic       led_1,

	output logic [2:0] TMDS,
	output logic       TMDS_clock,

	output logic       ps2a_cs_n, ps2a_mosi, ps2a_sclk,
	input  logic       ps2a_miso,
	output logic       ps2b_cs_n, ps2b_mosi, ps2b_sclk,
	input  logic       ps2b_miso,

	output logic [7:0] seg_n,
	output logic [2:0] seg_dig,

	output logic       sd_cs_n,
	output logic       sd_sck,
	output logic       sd_mosi,
	input  logic       sd_miso,
	input  logic       sd_cd,

	// SDRAM W9825G6KH (32 Mo)
	inout  wire [15:0] DRAM_DQ,
	output logic [12:0] DRAM_ADDR,
	output logic [1:0] DRAM_BA,
	output logic       DRAM_CAS_N,
	output logic       DRAM_RAS_N,
	output logic       DRAM_WE_N,
	output logic       DRAM_CS_N,
	output logic       DRAM_CKE,
	output logic       DRAM_CLK,
	output logic       DRAM_LDQM,
	output logic       DRAM_UDQM
);
`ifdef S16B                                  // macro du cœur s16b (rtl/gen/s16b)
	localparam int CORE_ID = 32'h1600_016B;   // lu par le menu : refuse les ROM 16A
`else
	localparam int CORE_ID = 32'h1600_016A;   // lu par le menu : refuse les ROM 16B
`endif

	// ================================================================== horloges
	logic clk48, clk24, sys_locked;
	logic clk_pixel, clk_pixel_x5, hdmi_locked;

	pll_s16 u_pll_s16 (
		.areset (1'b0),
		.inclk0 (sys_clk),
		.c0     (clk48),
		.c1     (clk24),
		.locked (sys_locked)
	);

	pll_hdmi u_pll_hdmi (
		.areset (1'b0),
		.inclk0 (sys_clk),
		.c0     (clk_pixel),
		.c1     (clk_pixel_x5),
		.locked (hdmi_locked)
	);

	localparam int CLK_MENU_HZ = 25_173_611;   // clk24

	// Horloge de la SDRAM : clk48 recopiée (sortie DDIO : 1 au front montant, 0 au descendant)
	altddio_out #(
		.extend_oe_disable      ("OFF"),
		.intended_device_family ("Cyclone 10 LP"),
		.invert_output          ("OFF"),
		.lpm_hint               ("UNUSED"),
		.lpm_type               ("altddio_out"),
		.oe_reg                 ("UNREGISTERED"),
		.power_up_high          ("OFF"),
		.width                  (1)
	) u_sdram_clk (
		.datain_h   (1'b1),
		.datain_l   (1'b0),
		.outclock   (clk48),
		.dataout    (DRAM_CLK),
		.aclr       (1'b0),
		.aset       (1'b0),
		.oe         (1'b1),
		.outclocken (1'b1),
		.sclr       (1'b0),
		.sset       (1'b0)
	);

	// ================================================================== resets
	// Le cœur a sa propre remise à zéro (jtframe_reset, sur pll_locked) ; le menu et
	// le domaine HDMI ont la leur.
	logic [3:0] menu_rst_sync = 4'hF;
	logic       menu_rst;
	always_ff @(posedge clk24 or negedge sys_locked)
		if (!sys_locked) menu_rst_sync <= 4'hF;
		else             menu_rst_sync <= {menu_rst_sync[2:0], 1'b0};
	assign menu_rst = menu_rst_sync[3];

	logic [2:0] pix_rst_sync = 3'b111;
	logic       pix_rst;
	always_ff @(posedge clk_pixel or negedge hdmi_locked)
		if (!hdmi_locked) pix_rst_sync <= 3'b111;
		else              pix_rst_sync <= {pix_rst_sync[1:0], 1'b0};
	assign pix_rst = pix_rst_sync[2];

	// ================================================================== manettes
	logic pa_conn, pa_up, pa_down, pa_left, pa_right, pa_start, pa_select, pa_any;
	logic pb_conn, pb_up, pb_down, pb_left, pb_right, pb_start, pb_select, pb_any;
	logic pa_cross, pa_circle, pa_square, pa_triangle, pa_l1, pa_r1, pa_l2, pa_r2;
	logic pb_cross, pb_circle, pb_square, pb_triangle, pb_l1, pb_r1, pb_l2, pb_r2;
	logic [7:0] pa_id, pb_id;

	ps2_pad #(.CLK_HZ(CLK_MENU_HZ)) u_pad_a (
		.clk (clk24), .reset (menu_rst),
		.ps_cs_n (ps2a_cs_n), .ps_mosi (ps2a_mosi), .ps_miso (ps2a_miso), .ps_sclk (ps2a_sclk),
		.connected (pa_conn), .id (pa_id), .any_button (pa_any),
		.up (pa_up), .down (pa_down), .left (pa_left), .right (pa_right),
		.start (pa_start), .select_ (pa_select),
		.b_cross (pa_cross), .b_circle (pa_circle), .b_square (pa_square), .b_triangle (pa_triangle),
		.l1 (pa_l1), .r1 (pa_r1), .l2 (pa_l2), .r2 (pa_r2)
	);

	ps2_pad #(.CLK_HZ(CLK_MENU_HZ)) u_pad_b (
		.clk (clk24), .reset (menu_rst),
		.ps_cs_n (ps2b_cs_n), .ps_mosi (ps2b_mosi), .ps_miso (ps2b_miso), .ps_sclk (ps2b_sclk),
		.connected (pb_conn), .id (pb_id), .any_button (pb_any),
		.up (pb_up), .down (pb_down), .left (pb_left), .right (pb_right),
		.start (pb_start), .select_ (pb_select),
		.b_cross (pb_cross), .b_circle (pb_circle), .b_square (pb_square), .b_triangle (pb_triangle),
		.l1 (pb_l1), .r1 (pb_r1), .l2 (pb_l2), .r2 (pb_r2)
	);

	// ================================================================== menu SD
	logic [26:0] dn_addr;
	logic [7:0]  dn_data;
	logic        dn_wr, dn_wait;
	logic        menu_core_reset, menu_visible, menu_pause;
	logic [31:0] menu_buttons;
	logic [31:0] core_cfg;    // options vidéo choisies dans le menu (scanlines, mires)
	logic [31:0] core_dip;    // DIP du jeu (fichier .dsw du jeu, page DIP du menu)
	logic        osd_we;
	logic [10:0] osd_addr, osd_data;

	menu_system #(.CLK_HZ(CLK_MENU_HZ), .CORE_ID(CORE_ID)) u_menu (
		.clk         (clk24),
		.reset       (menu_rst),
		.sd_cs_n     (sd_cs_n),
		.sd_sck      (sd_sck),
		.sd_mosi     (sd_mosi),
		.sd_miso     (sd_miso),
		.buttons     (menu_buttons),
		.dn_addr     (dn_addr),
		.dn_data     (dn_data),
		.dn_wr       (dn_wr),
		.dn_wait     (dn_wait),
		.core_reset  (menu_core_reset),
		.osd_visible (menu_visible),
		.core_pause  (menu_pause),
		.core_cfg    (core_cfg),
		.core_dip    (core_dip),
		.led         (),
		.osd_we      (osd_we),
		.osd_addr    (osd_addr),
		.osd_data    (osd_data),
		.cpu_trap    ()
	);

	// Le menu voit L2 / R2 sur son bit « L1 » (ouvrir / fermer le menu), comme FPGA_SNES.
	logic [1:0] key_meta, cd_meta;
	always_ff @(posedge clk24) begin
		key_meta <= {key_meta[0], ~key_1};
		cd_meta  <= {cd_meta[0], sd_cd};
		menu_buttons <= {16'd0,
		                 cd_meta[1], pb_conn, pa_conn, key_meta[1],
		                 1'b0, pa_l2 | pa_r2 | pb_l2 | pb_r2,
		                 pa_select | pb_select, pa_start | pb_start,
		                 pa_triangle | pb_triangle, pa_square | pb_square,
		                 pa_circle | pb_circle, pa_cross | pb_cross,
		                 pa_right | pb_right, pa_left | pb_left, pa_down | pb_down, pa_up | pb_up};
	end

	// ================================================================== commandes du jeu
	// Disposition MiST de JTFRAME (actif à 1) : 0 droite, 1 gauche, 2 bas, 3 haut,
	// 4 bouton 1 (CARRÉ), 5 bouton 2 (CROIX), 6 bouton 3 (ROND), 7 bouton 4 (TRIANGLE).
	// START = START, pièce = SELECT, manette 2 = joueur 2 ; KEY1 = START du joueur 1.
	// Coupées quand le menu est ouvert ou une mire affichée.
	logic [15:0] joy1_24, joy2_24;
	logic  [3:0] start_24, coin_24;
	always_ff @(posedge clk24) begin
		joy1_24  <= (menu_visible | menu_pause) ? 16'd0 :
		            {8'd0, pa_triangle, pa_circle, pa_cross, pa_square, pa_up, pa_down, pa_left, pa_right};
		joy2_24  <= (menu_visible | menu_pause) ? 16'd0 :
		            {8'd0, pb_triangle, pb_circle, pb_cross, pb_square, pb_up, pb_down, pb_left, pb_right};
		start_24 <= (menu_visible | menu_pause) ? 4'd0 : {2'd0, pb_start, pa_start | key_meta[1]};
		coin_24  <= (menu_visible | menu_pause) ? 4'd0 : {2'd0, pb_select, pa_select};
	end

	// vers clk48 (même PLL, en phase) : un registre suffit
	logic [15:0] joy1, joy2;
	logic  [3:0] start_btn, coin_btn;
	logic [31:0] dipsw;
	logic        osd_shown, rst_req;
	logic  [1:0] rst_btn_meta = 2'b11;
	always_ff @(posedge clk48) begin
		joy1      <= joy1_24;
		joy2      <= joy2_24;
		start_btn <= start_24;
		coin_btn  <= coin_24;
		dipsw     <= core_dip;
		osd_shown <= menu_visible | menu_pause;
		rst_btn_meta <= {rst_btn_meta[0], sys_rst_n};
		rst_req   <= ~rst_btn_meta[1];
	end

	// ================================================================== chargement
	logic        ioctl_rom, ioctl_wr, dwnld_busy;
	logic [25:0] ioctl_addr;
	logic  [7:0] ioctl_dout;

	s16_loader u_loader (
		.clk48      (clk48),
		.loading    (menu_core_reset),
		.dn_addr    (dn_addr),
		.dn_data    (dn_data),
		.dn_wr      (dn_wr),
		.dn_wait    (dn_wait),
		.ioctl_rom  (ioctl_rom),
		.ioctl_addr (ioctl_addr),
		.ioctl_dout (ioctl_dout),
		.ioctl_wr   (ioctl_wr)
	);

	// ================================================================== jeu
	logic  [4:0] vid_r, vid_g, vid_b;
	logic        LHBL, LVBL, pxl_cen;
	logic signed [15:0] audio_l, audio_r;

	s16_system u_s16 (
		.clk48        (clk48),
		.clk24        (clk24),
		.pll_locked   (sys_locked),
		.rst_req      (rst_req),
		.osd_shown    (osd_shown),
		.ioctl_rom    (ioctl_rom),
		.ioctl_addr   (ioctl_addr),
		.ioctl_dout   (ioctl_dout),
		.ioctl_wr     (ioctl_wr),
		.dwnld_busy   (dwnld_busy),
		.joy1         (joy1),
		.joy2         (joy2),
		.start_btn    (start_btn),
		.coin_btn     (coin_btn),
		.service      (1'b0),
		.dipsw        (dipsw),
		.vid_r        (vid_r),
		.vid_g        (vid_g),
		.vid_b        (vid_b),
		.LHBL         (LHBL),
		.LVBL         (LVBL),
		.HS           (),
		.VS           (),
		.pxl_cen      (pxl_cen),
		.pxl2_cen     (),
		.audio_l      (audio_l),
		.audio_r      (audio_r),
		.audio_sample (),
		.led          (),
		.SDRAM_DQ     (DRAM_DQ),
		.SDRAM_A      (DRAM_ADDR),
		.SDRAM_DQML   (DRAM_LDQM),
		.SDRAM_DQMH   (DRAM_UDQM),
		.SDRAM_nWE    (DRAM_WE_N),
		.SDRAM_nCAS   (DRAM_CAS_N),
		.SDRAM_nRAS   (DRAM_RAS_N),
		.SDRAM_nCS    (DRAM_CS_N),
		.SDRAM_BA     (DRAM_BA),
		.SDRAM_CKE    (DRAM_CKE)
	);

	// ================================================================== vidéo
	logic [23:0] rgb_game, rgb;
	logic [9:0]  cx, cy;
	logic [9:0]  frame_width, frame_height, screen_width, screen_height;

	s16_video u_video (
		.clk_sys   (clk48),
		.pxl_cen   (pxl_cen),
		.r         (vid_r),
		.g         (vid_g),
		.b         (vid_b),
		.LHBL      (LHBL),
		.LVBL      (LVBL),
		.cfg       (core_cfg),
		.clk_pixel (clk_pixel),
		.cx        (cx),
		.cy        (cy),
		.rgb       (rgb_game)
	);

	osd_text u_osd (
		.clk_sys     (clk24),
		.we          (osd_we),
		.waddr       (osd_addr),
		.wdata       (osd_data),
		.visible_sys (menu_visible),
		.clk_pixel   (clk_pixel),
		.cx          (cx),
		.cy          (cy),
		.rgb_in      (rgb_game),
		.rgb_out     (rgb)
	);

	// ================================================================== audio
	// horloge audio 48 kHz = 25,2 MHz / 525 (comme FPGA_SNES)
	logic [9:0] audio_div = '0;
	logic       clk_audio = 1'b0;
	always_ff @(posedge clk_pixel) begin
		audio_div <= (audio_div == 10'd524) ? 10'd0 : audio_div + 10'd1;
		clk_audio <= (audio_div < 10'd262);
	end

	// son du cœur (16 bits signés, stéréo) vers le domaine pixel : double bascule,
	// puis on ne garde qu'une valeur stable sur deux cycles ; muet quand le menu est ouvert
	logic [31:0] aud_sys, aud_m1, aud_m2, aud_stable;
	always_ff @(posedge clk48) aud_sys <= osd_shown ? 32'd0 : {audio_l, audio_r};
	always_ff @(posedge clk_pixel) begin
		aud_m1 <= aud_sys;
		aud_m2 <= aud_m1;
		if (aud_m1 == aud_m2) aud_stable <= aud_m2;
	end

	logic [15:0] audio_sample_word [1:0];
	always_ff @(posedge clk_audio) begin
		audio_sample_word[0] <= aud_stable[31:16];
		audio_sample_word[1] <= aud_stable[15:0];
	end

	hdmi #(
		.VIDEO_ID_CODE      (1),            // 640x480 @ 60 Hz
		.DVI_OUTPUT         (1'b0),
		.VIDEO_REFRESH_RATE (60.0),
		.AUDIO_RATE         (48000),
		.AUDIO_BIT_WIDTH    (16),
		.VENDOR_NAME        ({"FPGA", 32'd0}),
		.PRODUCT_DESCRIPTION({"SYS16 C10LP", 40'd0})
	) u_hdmi (
		.clk_pixel_x5      (clk_pixel_x5),
		.clk_pixel         (clk_pixel),
		.clk_audio         (clk_audio),
		.reset             (pix_rst),
		.rgb               (rgb),
		.audio_sample_word (audio_sample_word),
		.tmds              (TMDS),
		.tmds_clock        (TMDS_clock),
		.cx                (cx),
		.cy                (cy),
		.frame_width       (frame_width),
		.frame_height      (frame_height),
		.screen_width      (screen_width),
		.screen_height     (screen_height)
	);

	// ================================================================== diagnostic 7 segments
	seg7_diag #(.CLK_HZ(CLK_MENU_HZ)) u_diag (
		.clk      (clk24),
		.id_a     (pa_id),
		.btn_a    (pa_any),
		.pad_b    (pb_conn),
		.j_up     (joy1_24[3]),
		.j_down   (joy1_24[2]),
		.j_left   (joy1_24[1]),
		.j_right  (joy1_24[0]),
		.j_action (|joy1_24[7:4]),
		.seg_n    (seg_n),
		.dig      (seg_dig)
	);

	// ================================================================== LED
	// clignotement rapide si une manette répond, lent sinon
	logic [24:0] blink = '0;
	always_ff @(posedge clk24) blink <= blink + 25'd1;
	assign led_1 = (pa_conn | pb_conn) ? blink[22] : blink[24];
endmodule
