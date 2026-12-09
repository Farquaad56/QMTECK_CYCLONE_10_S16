// PLL HDMI pour Cyclone 10 LP (QMTECH Cyclone 10 Starter Kit V3)
// Entree : 50 MHz (PIN_G1)
//   c0 = 25,2 MHz  -> horloge pixel 640x480 @ 60 Hz   (50 x 63 / 125)
//   c1 = 126  MHz  -> horloge pixel x5 (DDR : 252 Mbit/s par paire TMDS) (50 x 63 / 25)
// VCO = 630 MHz (plage Cyclone 10 LP : 600-1300 MHz)
// Equivalent a ce que genere l'IP Catalog "ALTPLL", ecrit a la main pour etre lisible.
`timescale 1 ps / 1 ps
module pll_hdmi (
    input  wire areset,
    input  wire inclk0,
    output wire c0,
    output wire c1,
    output wire locked
);
    wire [4:0] clk;
    assign c0 = clk[0];
    assign c1 = clk[1];

    altpll altpll_component (
        .areset (areset),
        .inclk  ({1'b0, inclk0}),
        .clk    (clk),
        .locked (locked),
        .activeclock (), .clkbad (), .clkena ({6{1'b1}}), .clkloss (),
        .clkswitch (1'b0), .configupdate (1'b0), .enable0 (), .enable1 (),
        .extclk (), .extclkena ({4{1'b1}}), .fbin (1'b1), .fbmimicbidir (),
        .fbout (), .fref (), .icdrclk (), .pfdena (1'b1),
        .phasecounterselect ({4{1'b1}}), .phasedone (), .phasestep (1'b1),
        .phaseupdown (1'b1), .pllena (1'b1), .scanaclr (1'b0), .scanclk (1'b0),
        .scanclkena (1'b1), .scandata (1'b0), .scandataout (), .scandone (),
        .scanread (1'b0), .scanwrite (1'b0), .sclkout0 (), .sclkout1 (), .vcooverrange (),
        .vcounderrange ()
    );
    defparam
        altpll_component.bandwidth_type = "AUTO",
        altpll_component.clk0_divide_by = 125,
        altpll_component.clk0_duty_cycle = 50,
        altpll_component.clk0_multiply_by = 63,
        altpll_component.clk0_phase_shift = "0",
        altpll_component.clk1_divide_by = 25,
        altpll_component.clk1_duty_cycle = 50,
        altpll_component.clk1_multiply_by = 63,
        altpll_component.clk1_phase_shift = "0",
        altpll_component.compensate_clock = "CLK0",
        altpll_component.inclk0_input_frequency = 20000,
        altpll_component.intended_device_family = "Cyclone 10 LP",
        altpll_component.lpm_hint = "CBX_MODULE_PREFIX=pll_hdmi",
        altpll_component.lpm_type = "altpll",
        altpll_component.operation_mode = "NORMAL",
        altpll_component.pll_type = "AUTO",
        altpll_component.port_activeclock = "PORT_UNUSED",
        altpll_component.port_areset = "PORT_USED",
        altpll_component.port_clkbad0 = "PORT_UNUSED",
        altpll_component.port_clkbad1 = "PORT_UNUSED",
        altpll_component.port_clkloss = "PORT_UNUSED",
        altpll_component.port_clkswitch = "PORT_UNUSED",
        altpll_component.port_configupdate = "PORT_UNUSED",
        altpll_component.port_fbin = "PORT_UNUSED",
        altpll_component.port_inclk0 = "PORT_USED",
        altpll_component.port_inclk1 = "PORT_UNUSED",
        altpll_component.port_locked = "PORT_USED",
        altpll_component.port_pfdena = "PORT_UNUSED",
        altpll_component.port_phasecounterselect = "PORT_UNUSED",
        altpll_component.port_phasedone = "PORT_UNUSED",
        altpll_component.port_phasestep = "PORT_UNUSED",
        altpll_component.port_phaseupdown = "PORT_UNUSED",
        altpll_component.port_pllena = "PORT_UNUSED",
        altpll_component.port_scanaclr = "PORT_UNUSED",
        altpll_component.port_scanclk = "PORT_UNUSED",
        altpll_component.port_scanclkena = "PORT_UNUSED",
        altpll_component.port_scandata = "PORT_UNUSED",
        altpll_component.port_scandataout = "PORT_UNUSED",
        altpll_component.port_scandone = "PORT_UNUSED",
        altpll_component.port_scanread = "PORT_UNUSED",
        altpll_component.port_scanwrite = "PORT_UNUSED",
        altpll_component.port_clk0 = "PORT_USED",
        altpll_component.port_clk1 = "PORT_USED",
        altpll_component.port_clk2 = "PORT_UNUSED",
        altpll_component.port_clk3 = "PORT_UNUSED",
        altpll_component.port_clk4 = "PORT_UNUSED",
        altpll_component.port_clkena0 = "PORT_UNUSED",
        altpll_component.port_clkena1 = "PORT_UNUSED",
        altpll_component.port_clkena2 = "PORT_UNUSED",
        altpll_component.port_clkena3 = "PORT_UNUSED",
        altpll_component.port_clkena4 = "PORT_UNUSED",
        altpll_component.port_extclk0 = "PORT_UNUSED",
        altpll_component.port_extclk1 = "PORT_UNUSED",
        altpll_component.port_extclk2 = "PORT_UNUSED",
        altpll_component.port_extclk3 = "PORT_UNUSED",
        altpll_component.self_reset_on_loss_lock = "OFF",
        altpll_component.width_clock = 5;
endmodule
