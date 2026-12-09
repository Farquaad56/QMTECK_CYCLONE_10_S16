// Modèles vides des primitives Intel (lint Verilator de s16_top seulement).
module altpll #(parameter bandwidth_type="", clk0_divide_by=1, clk0_duty_cycle=50,
  clk0_multiply_by=1, clk0_phase_shift="", clk1_divide_by=1, clk1_duty_cycle=50,
  clk1_multiply_by=1, clk1_phase_shift="", compensate_clock="", inclk0_input_frequency=0,
  intended_device_family="", lpm_hint="", lpm_type="", operation_mode="", pll_type="",
  port_activeclock="", port_areset="", port_clkbad0="", port_clkbad1="", port_clkloss="",
  port_clkswitch="", port_configupdate="", port_fbin="", port_inclk0="", port_inclk1="",
  port_locked="", port_pfdena="", port_phasecounterselect="", port_phasedone="",
  port_phasestep="", port_phaseupdown="", port_pllena="", port_scanaclr="", port_scanclk="",
  port_scanclkena="", port_scandata="", port_scandataout="", port_scandone="",
  port_scanread="", port_scanwrite="", port_clk0="", port_clk1="", port_clk2="", port_clk3="",
  port_clk4="", port_clk5="", port_clkena0="", port_clkena1="", port_clkena2="",
  port_clkena3="", port_clkena4="", port_clkena5="", port_extclk0="", port_extclk1="",
  port_extclk2="", port_extclk3="", self_reset_on_loss_lock="", width_clock=5)
  (input areset, input [1:0] inclk, output [4:0] clk, output locked,
   input activeclock, clkbad, clkena, clkloss, clkswitch, configupdate, enable0, enable1,
   extclk, extclkena, fbin, fbmimicbidir, fbout, fref, icdrclk, pfdena,
   phasecounterselect, phasedone, phasestep, phaseupdown, pllena, scanaclr, scanclk,
   scanclkena, scandata, scandataout, scandone, scanread, scanwrite, sclkout0, sclkout1,
   vcooverrange, vcounderrange);
  assign clk = {5{inclk[0]}}; assign locked = 1'b1;
endmodule
module altddio_out #(parameter extend_oe_disable="", intended_device_family="",
  invert_output="", lpm_hint="", lpm_type="", oe_reg="", power_up_high="", width=1)
  (input [width-1:0] datain_h, datain_l, input outclock, output [width-1:0] dataout,
   input aclr, aset, oe, outclocken, sclr, sset);
  assign dataout = outclock ? datain_h : datain_l;
endmodule
// hdl-util/hdmi ne passe pas Verilator 5.020 (constantes réelles) : modèle vide ici
module hdmi #(parameter int VIDEO_ID_CODE=1, parameter bit DVI_OUTPUT=0,
  parameter real VIDEO_REFRESH_RATE=60.0, parameter int AUDIO_RATE=48000,
  parameter int AUDIO_BIT_WIDTH=16, parameter bit [8*8-1:0] VENDOR_NAME=0,
  parameter bit [8*16-1:0] PRODUCT_DESCRIPTION=0)
  (input clk_pixel_x5, clk_pixel, clk_audio, reset, input [23:0] rgb,
   input [AUDIO_BIT_WIDTH-1:0] audio_sample_word [1:0],
   output [2:0] tmds, output tmds_clock, output logic [9:0] cx, cy,
   output [9:0] frame_width, frame_height, screen_width, screen_height);
  assign tmds = 3'd0; assign tmds_clock = 1'b0;
  assign frame_width = 10'd800; assign frame_height = 10'd525;
  assign screen_width = 10'd640; assign screen_height = 10'd480;
  always_ff @(posedge clk_pixel) begin
    cx <= (cx == 10'd799) ? 10'd0 : cx + 10'd1;
    if (cx == 10'd799) cy <= (cy == 10'd524) ? 10'd0 : cy + 10'd1;
  end
endmodule
