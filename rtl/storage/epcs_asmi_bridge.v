// Minimal bit-banged EPCS4 Active Serial (cyclone_asmiblock) bridge.
//
// Security & safety guarantees:
//   - Strictly gated to boot_overlay == 1. Guest Spectrum code cannot read or
//     write this port, and dropping boot_overlay immediately tri-states
//     cyclone_asmiblock (oe=1) and parks nCSO=1, DCLK=0, ASDO=1.
//   - Zero M4K blocks; ~20-30 LEs on Cyclone I EP1C12.
//   - Two-FF synchronizer on DATA0 (data0out) keeps dedicated ASMI pad timing
//     decoupled from the 85.909 MHz CPU fabric.
//
// Boot I/O port map (default PORT_ADDR = 8'hF1, active only when boot_overlay=1):
//   Write bit [0]: ASDO  (sdoin, MOSI)
//   Write bit [1]: DCLK  (dclkin, SCK)
//   Write bit [2]: nCSO  (scein, active-low chip select: 0=selected, 1=idle)
//   Write bit [3]: OE_EN (1=enable ASMI drivers -> oe=0; 0=disable/Hi-Z -> oe=1)
//                  Writing OE_EN=0 also parks nCSO=1, DCLK=0, ASDO=1.
//   Read  bit [0]: DATA0 (synchronized data0out, MISO)
//   Read  bit [1]: DCLK  readback
//   Read  bit [2]: nCSO  readback
//   Read  bit [3]: OE_EN readback
//   Read  bit [4]: ASDO  readback
//   Read  [7:5]  : 3'b000
module epcs_asmi_bridge #(
    parameter [0:0] SIM_MODEL = 1'b0,
    parameter [7:0] PORT_ADDR = 8'hf1
) (
    input  wire        clk_sys,
    input  wire        rst_n,
    input  wire        boot_overlay,

    input  wire        boot_bus_req,
    input  wire        boot_bus_io,
    input  wire        boot_bus_we,
    input  wire [15:0] boot_bus_addr,
    input  wire [7:0]  boot_bus_wdata,
    output wire        boot_bus_ready,
    output reg  [7:0]  boot_bus_rdata,

    // Simulation hooks (active when SIM_MODEL == 1; parked outputs otherwise)
    output wire        sim_dclk,
    output wire        sim_sce_n,
    output wire        sim_sdo,
    output wire        sim_oe_n,
    input  wire        sim_data0
);
    wire [7:0] port_number = boot_bus_addr[7:0];
    wire unused_inputs = &{1'b0, boot_bus_addr[15:8], boot_bus_wdata[7:4]};

    wire selected = rst_n && boot_overlay && boot_bus_req && boot_bus_io &&
                    (port_number == PORT_ADDR);

    reg asdo_r;
    reg dclk_r;
    reg ncso_r;
    reg oe_en_r;
    reg data0_meta;
    reg data0_sync;

    // Immediate combinational park when boot_overlay drops or OE_EN is clear.
    wire active_drive = rst_n && boot_overlay && oe_en_r;
    wire asmi_oe_n    = !active_drive;  // cyclone_asmiblock: oe=1 disables (Hi-Z)
    wire asmi_sce_n   = active_drive ? ncso_r : 1'b1;
    wire asmi_dclk    = active_drive ? dclk_r : 1'b0;
    wire asmi_sdo     = active_drive ? asdo_r : 1'b1;
    wire data0_raw;

    assign sim_dclk  = asmi_dclk;
    assign sim_sce_n = asmi_sce_n;
    assign sim_sdo   = asmi_sdo;
    assign sim_oe_n  = asmi_oe_n;

    generate
        if (SIM_MODEL) begin : gen_sim
            assign data0_raw = sim_data0;
        end else begin : gen_asmi
            wire unused_sim_data0 = sim_data0;
            cyclone_asmiblock u_asmi (
                .dclkin   (asmi_dclk),
                .scein    (asmi_sce_n),
                .sdoin    (asmi_sdo),
                .oe       (asmi_oe_n),
                .data0out (data0_raw)
            );
        end
    endgenerate

    assign boot_bus_ready = selected;

    always @* begin
        boot_bus_rdata = 8'hff;
        if (selected && !boot_bus_we)
            boot_bus_rdata = {3'b000, asdo_r, oe_en_r, ncso_r, dclk_r, data0_sync};
    end

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            asdo_r     <= 1'b1;
            dclk_r     <= 1'b0;
            ncso_r     <= 1'b1;
            oe_en_r    <= 1'b0;
            data0_meta <= 1'b1;
            data0_sync <= 1'b1;
        end else begin
            data0_meta <= data0_raw;
            data0_sync <= data0_meta;

            if (!boot_overlay) begin
                asdo_r  <= 1'b1;
                dclk_r  <= 1'b0;
                ncso_r  <= 1'b1;
                oe_en_r <= 1'b0;
            end else if (selected && boot_bus_we) begin
                oe_en_r <= boot_bus_wdata[3];
                if (boot_bus_wdata[3]) begin
                    asdo_r <= boot_bus_wdata[0];
                    dclk_r <= boot_bus_wdata[1];
                    ncso_r <= boot_bus_wdata[2];
                end else begin
                    asdo_r <= 1'b1;
                    dclk_r <= 1'b0;
                    ncso_r <= 1'b1;
                end
            end
        end
    end
endmodule
