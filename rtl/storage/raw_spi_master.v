// Shared Mode-0 (CPOL=0, CPHA=0) 8-bit full-duplex SPI master.
//
// Designed for 85.909 MHz clk_sys on Cyclone I EP1C12:
//   - INIT_HALF_CYCLES = 108 -> 397.7 kHz SPI init clock (<= 400 kHz SD spec)
//   - FAST_HALF_CYCLES =   2 -> 21.48 MHz SPI fast clock (<= 25 MHz SD spec)
//   - All physical SPI outputs (spi_cs_n, spi_sck, spi_mosi) are registered.
//   - Usable by both boot/menu SD software drivers (CMD17/CMD24) and future
//     guest-mode DivMMC (ports E7h/EBh) without duplicating the shifter.
module raw_spi_master #(
    parameter [7:0] INIT_HALF_CYCLES = 8'd108,
    parameter [7:0] FAST_HALF_CYCLES = 8'd2
) (
    input  wire       clk_sys,
    input  wire       rst_n,
    input  wire       quiesce,

    // Control updates (ignored while busy or quiescing)
    input  wire       ctrl_we,
    input  wire       ctrl_cs_n,
    input  wire       ctrl_fast_clk,

    // Full-duplex 8-bit byte transfer (tx_start ignored while busy or quiescing)
    input  wire       tx_start,
    input  wire [7:0] tx_data,
    output reg  [7:0] rx_data,
    output wire       busy,
    output reg        done,
    output wire       idle,

    // Readback of latched control state
    output reg        cs_n_reg,
    output reg        fast_clk_reg,

    // Registered Mode-0 SPI physical outputs and MISO input
    output wire       spi_cs_n,
    output reg        spi_sck,
    output reg        spi_mosi,
    input  wire       spi_miso
);
    reg       shifting;
    reg [7:0] div_cnt;
    reg [2:0] bit_cnt;
    reg [6:0] tx_shift;

    wire next_fast_clk = (ctrl_we && !shifting && !quiesce) ? ctrl_fast_clk : fast_clk_reg;
    wire [7:0] half_cycles = next_fast_clk ? FAST_HALF_CYCLES : INIT_HALF_CYCLES;
    wire [7:0] half_period_m1 = (half_cycles > 8'd0) ? (half_cycles - 8'd1) : 8'd0;

    assign busy     = shifting;
    assign idle     = !shifting && !done;
    assign spi_cs_n = cs_n_reg;

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            shifting     <= 1'b0;
            done         <= 1'b0;
            div_cnt      <= 8'd0;
            bit_cnt      <= 3'd0;
            tx_shift     <= 7'h7f;
            rx_data      <= 8'hff;
            cs_n_reg     <= 1'b1;
            fast_clk_reg <= 1'b0;
            spi_sck      <= 1'b0;
            spi_mosi     <= 1'b1;
        end else begin
            done <= 1'b0;

            if (!shifting) begin
                if (ctrl_we && !quiesce) begin
                    cs_n_reg     <= ctrl_cs_n;
                    fast_clk_reg <= ctrl_fast_clk;
                end

                if (tx_start && !quiesce) begin
                    shifting <= 1'b1;
                    spi_sck  <= 1'b0;
                    spi_mosi <= tx_data[7];
                    tx_shift <= tx_data[6:0];
                    bit_cnt  <= 3'd0;
                    div_cnt  <= half_period_m1;
                end
            end else if (div_cnt != 8'd0) begin
                div_cnt <= div_cnt - 8'd1;
            end else begin
                div_cnt <= half_period_m1;
                spi_sck <= !spi_sck;
                if (!spi_sck) begin
                    // Rising edge of SCK (Mode 0): sample MISO MSB-first.
                    rx_data <= {rx_data[6:0], spi_miso};
                end else if (bit_cnt == 3'd7) begin
                    // 8th falling edge of SCK: transfer complete, park MOSI high.
                    shifting <= 1'b0;
                    done     <= 1'b1;
                    spi_mosi <= 1'b1;
                end else begin
                    // Falling edge of SCK: advance MOSI to next bit.
                    spi_mosi <= tx_shift[6];
                    tx_shift <= {tx_shift[5:0], 1'b1};
                    bit_cnt  <= bit_cnt + 3'd1;
                end
            end
        end
    end
endmodule
