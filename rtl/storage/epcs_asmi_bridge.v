// Fast hardware-accelerated EPCS4 Active Serial (cyclone_asmiblock) bridge.
//
// Security & safety guarantees:
//   - Strictly gated to boot_overlay == 1. Guest Spectrum code cannot read or
//     write either port, and dropping boot_overlay immediately aborts any
//     active shift, tri-states cyclone_asmiblock (oe=1), and parks nCSO=1,
//     DCLK=0, ASDO=1.
//   - Zero M4K blocks; ~45 LEs on Cyclone I EP1C12.
//   - Two-FF synchronizer on DATA0 (data0out) keeps dedicated ASMI pad timing
//     decoupled from the 85.909 MHz CPU fabric.
//   - Hardware Mode-0 8-bit shifter clocks DCLK at clk_sys / (2 * HALF_CYCLES)
//     (default HALF_CYCLES=8 -> 5.37 MHz at 85.909 MHz) and samples data0_sync
//     at the end of DCLK=1 (>140 ns setup margin through cyclone_asmiblock +
//     2-FF sync).
//
// Boot I/O port map (active only when boot_overlay=1):
//   PORT_ADDR (default 8'hF1) - Control & bit-bang compatibility:
//     Write bit [0]: ASDO  (sdoin, MOSI)
//     Write bit [1]: DCLK  (dclkin, SCK)
//     Write bit [2]: nCSO  (scein, active-low chip select: 0=selected, 1=idle)
//     Write bit [3]: OE_EN (1=enable ASMI drivers -> oe=0; 0=disable/Hi-Z -> oe=1)
//                    Writing OE_EN=0 also parks nCSO=1, DCLK=0, ASDO=1.
//                    Writes stall while hardware shift is busy.
//     Read  bit [0]: DATA0 (synchronized data0out, MISO)
//     Read  bit [1]: DCLK  readback
//     Read  bit [2]: nCSO  readback
//     Read  bit [3]: OE_EN readback
//     Read  bit [4]: ASDO  readback
//     Read  [6:5]  : 2'b00
//     Read  bit [7]: BUSY  (1 while hardware 8-bit shifter is active)
//   PORT_DATA (default 8'hF8) - Hardware 8-bit Mode-0 SPI byte shifter:
//     Write: Starts shifting boot_bus_wdata MSB-first (when OE_EN=1).
//            Stalls while previous shift is busy, then retires immediately so
//            the Z80 can overlap loop overhead with SPI shifting.
//     Read : Stalls while busy, then returns last received 8-bit rx_data.
module epcs_asmi_bridge #(
    parameter [0:0] SIM_MODEL   = 1'b0,
    parameter [7:0] PORT_ADDR   = 8'hf1,
    parameter [7:0] PORT_DATA   = 8'hf8,
    parameter [3:0] HALF_CYCLES = 4'd8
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
    localparam [3:0] HALF_M1 = (HALF_CYCLES > 4'd0) ? (HALF_CYCLES - 4'd1) : 4'd0;

    wire [7:0] port_number = boot_bus_addr[7:0];
    wire unused_high_addr  = &{1'b0, boot_bus_addr[15:8]};

    wire is_ctrl  = (port_number == PORT_ADDR);
    wire is_data  = (port_number == PORT_DATA);
    wire selected = rst_n && boot_overlay && boot_bus_req && boot_bus_io &&
                    (is_ctrl || is_data);

    reg       asdo_r;
    reg       dclk_r;
    reg       ncso_r;
    reg       oe_en_r;
    reg       data0_meta;
    reg       data0_sync;

    // Hardware 8-bit Mode-0 SPI shifter state
    reg       shifting;
    reg [3:0] div_cnt;
    reg [2:0] bit_cnt;
    reg [6:0] tx_shift;
    reg [7:0] rx_data;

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

    // Control reads are always ready (for status/busy polling); control writes
    // and all data-port accesses wait until any in-flight shift completes.
    assign boot_bus_ready = selected && ((is_ctrl && !boot_bus_we) || !shifting);

    always @* begin
        boot_bus_rdata = 8'hff;
        if (selected && !boot_bus_we) begin
            if (is_ctrl)
                boot_bus_rdata = {shifting, 2'b00, asdo_r, oe_en_r, ncso_r, dclk_r, data0_sync};
            else
                boot_bus_rdata = rx_data;
        end
    end

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            asdo_r     <= 1'b1;
            dclk_r     <= 1'b0;
            ncso_r     <= 1'b1;
            oe_en_r    <= 1'b0;
            data0_meta <= 1'b1;
            data0_sync <= 1'b1;
            shifting   <= 1'b0;
            div_cnt    <= 4'd0;
            bit_cnt    <= 3'd0;
            tx_shift   <= 7'h7f;
            rx_data    <= 8'hff;
        end else begin
            data0_meta <= data0_raw;
            data0_sync <= data0_meta;

            if (!boot_overlay) begin
                asdo_r   <= 1'b1;
                dclk_r   <= 1'b0;
                ncso_r   <= 1'b1;
                oe_en_r  <= 1'b0;
                shifting <= 1'b0;
            end else if (shifting) begin
                if (div_cnt != 4'd0) begin
                    div_cnt <= div_cnt - 4'd1;
                end else begin
                    div_cnt <= HALF_M1;
                    if (!dclk_r) begin
                        // Rising edge: EPCS4 latches ASDO; DATA0 stays valid while DCLK=1.
                        dclk_r <= 1'b1;
                    end else begin
                        // End of DCLK=1: sample synchronized DATA0 right before falling edge.
                        rx_data <= {rx_data[6:0], data0_sync};
                        dclk_r  <= 1'b0;
                        if (bit_cnt == 3'd7) begin
                            shifting <= 1'b0;
                            asdo_r   <= 1'b1;
                        end else begin
                            asdo_r   <= tx_shift[6];
                            tx_shift <= {tx_shift[5:0], 1'b1};
                            bit_cnt  <= bit_cnt + 3'd1;
                        end
                    end
                end
            end else if (selected && boot_bus_we) begin
                if (is_ctrl) begin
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
                end else if (is_data && oe_en_r) begin
                    shifting <= 1'b1;
                    dclk_r   <= 1'b0;
                    asdo_r   <= boot_bus_wdata[7];
                    tx_shift <= boot_bus_wdata[6:0];
                    bit_cnt  <= 3'd0;
                    div_cnt  <= HALF_M1;
                end
            end
        end
    end
endmodule
