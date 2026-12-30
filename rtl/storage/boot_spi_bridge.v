// Registered-friendly I/O bridge exposing raw_spi_master on boot ports F2h/F3h.
//
// Active strictly when boot_overlay == 1. Zero M4K blocks, zero latches,
// zero combinational loops (~15 LEs on Cyclone I EP1C12).
//
// Port map (decoded on boot_bus_addr[7:0], gated by boot_overlay && sd_owner_boot):
//   PORT_CTRL (F2h):
//     Write: [0]=cs_n (1=deselected, 0=selected),
//            [1]=fast_clk (0=~398 kHz init, 1=~21.5 MHz fast).
//            Waits while SPI is busy unless quiescing.
//     Read : {5'b00000, fast_clk_reg, cs_n_reg, busy}. Always ready so firmware
//            can poll busy without stalling.
//   PORT_DATA (F3h):
//     Write: Starts an 8-bit Mode-0 full-duplex transfer of boot_bus_wdata.
//            Waits while SPI is busy unless quiescing.
//     Read : Returns last received rx_data byte. Waits while SPI is busy unless
//            quiescing so back-to-back OUT (F3h) / IN (F3h) never reads stale data.
module boot_spi_bridge #(
    parameter [7:0] PORT_CTRL = 8'hf2,
    parameter [7:0] PORT_DATA = 8'hf3
) (
    input  wire        rst_n,
    input  wire        boot_overlay,
    input  wire        sd_owner_boot,
    input  wire        media_quiesce,

    input  wire        boot_bus_req,
    input  wire        boot_bus_io,
    input  wire        boot_bus_we,
    input  wire [15:0] boot_bus_addr,
    input  wire [7:0]  boot_bus_wdata,
    output wire        boot_bus_ready,
    output reg  [7:0]  boot_bus_rdata,

    output wire        ctrl_we,
    output wire        ctrl_cs_n,
    output wire        ctrl_fast_clk,
    output wire        tx_start,
    output wire [7:0]  tx_data,
    input  wire [7:0]  rx_data,
    input  wire        busy,
    input  wire        cs_n_reg,
    input  wire        fast_clk_reg
);
    wire [7:0] port_number = boot_bus_addr[7:0];
    wire unused_high_addr = &{1'b0, boot_bus_addr[15:8]};

    wire is_ctrl = (port_number == PORT_CTRL);
    wire is_data = (port_number == PORT_DATA);
    wire selected = rst_n && boot_overlay && boot_bus_req && boot_bus_io &&
                    (is_ctrl || is_data);
    wire owner_ok = sd_owner_boot && !media_quiesce;
    wire can_xfer = !busy || !owner_ok;

    assign boot_bus_ready = selected && ((is_ctrl && !boot_bus_we) || can_xfer);
    assign ctrl_we        = selected && is_ctrl && boot_bus_we && owner_ok && !busy;
    assign ctrl_cs_n      = boot_bus_wdata[0];
    assign ctrl_fast_clk  = boot_bus_wdata[1];
    assign tx_start       = selected && is_data && boot_bus_we && owner_ok && !busy;
    assign tx_data        = boot_bus_wdata;

    always @* begin
        boot_bus_rdata = 8'hff;
        if (selected && !boot_bus_we) begin
            if (is_ctrl)
                boot_bus_rdata = sd_owner_boot ? {5'b00000, fast_clk_reg, cs_n_reg, busy} : 8'h00;
            else
                boot_bus_rdata = sd_owner_boot ? rx_data : 8'hff;
        end
    end
endmodule
