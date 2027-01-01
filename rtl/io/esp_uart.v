// Lean 8N1 ESP8266 UART with 512-byte M4K RX FIFO for TRHMSX v1.51 (EP1C12).
//
// Compatible with ZX Spectrum Next UART I/O ports:
//   reg_sel == 2'd0 (port 133Bh): Write = TX byte, Read = status
//       bit 0: RX data available (!empty)
//       bit 1: TX busy (cannot accept new byte)
//       bit 2: RX FIFO full (512 bytes)
//       bit 3: RX framing error (sticky, cleared on status read)
//       bit 4: TX empty (!tx_busy)
//   reg_sel == 2'd1 (port 143Bh): Read = pop RX byte, Write = 14-bit prescaler
//       bit 7 == 0: prescaler[6:0]  <= wdata[6:0]
//       bit 7 == 1: prescaler[13:7] <= wdata[6:0]
//   reg_sel == 2'd2 (port 153Bh): Read = 8'h00 (UART 0 / ESP8266, 8N1)
//
// Uses an internal divide-by-3 tick from clk_sys (85.90908 MHz / 3 = 28.63636 MHz)
// so Next 28 MHz prescalers work directly within UART tolerance, and default
// prescaler = 249 gives 115,005 baud (0.17% error).
module esp_uart #(
    parameter [13:0] DEFAULT_PRESCALER = 14'd249
) (
    input  wire       clk_sys,
    input  wire       rst_n,
    input  wire       req,
    input  wire       we,
    input  wire [1:0] reg_sel,
    input  wire [7:0] wdata,
    output reg  [7:0] rdata,
    input  wire       rx_in,
    output reg        tx_out
);
    // Divide clk_sys by 3 -> 28.63636 MHz nominal UART base clock.
    reg [1:0] div3;
    wire ce_28m = (div3 == 2'd2);

    // 14-bit baud prescaler (clamped >= 4 when loaded into bit timers).
    reg [13:0] prescaler;
    wire [13:0] eff_prescaler = (prescaler < 14'd4) ? 14'd4 : prescaler;
    wire [13:0] bit_period    = eff_prescaler - 14'd1;
    wire [13:0] half_period   = {1'b0, eff_prescaler[13:1]} - 14'd1;

    // 2-FF synchronizer on asynchronous esp_txd (ESP -> FPGA) input.
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *) reg rx_sync0;
    reg rx_sync1;
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            rx_sync0 <= 1'b1;
            rx_sync1 <= 1'b1;
        end else begin
            rx_sync0 <= rx_in;
            rx_sync1 <= rx_sync0;
        end
    end

    // 512 x 8-bit M4K RX FIFO (1 M4K block on Cyclone I EP1C12).
    (* ramstyle = "M4K, no_rw_check" *) reg [7:0] rx_fifo [0:511];
    reg [8:0] rx_wr_ptr;
    reg [8:0] rx_rd_ptr;
    reg [9:0] rx_count;
    reg       rx_prime;
    reg [7:0] rx_q;

    wire rx_full  = rx_count[9];
    wire rx_avail = (rx_count != 10'd0) && !rx_prime;
    wire rx_pop   = req && !we && (reg_sel == 2'd1) && rx_avail;

    // RX state machine
    localparam [1:0] RX_IDLE  = 2'd0,
                     RX_START = 2'd1,
                     RX_DATA  = 2'd2,
                     RX_STOP  = 2'd3;
    reg [1:0]  rx_state;
    reg [13:0] rx_timer;
    reg [2:0]  rx_bit_idx;
    reg [7:0]  rx_shift;
    reg        rx_wr_pulse;
    reg [7:0]  rx_wr_data;
    reg        frame_err;

    // TX state machine
    reg        tx_busy;
    reg [13:0] tx_timer;
    reg [3:0]  tx_bits_rem;
    reg [8:0]  tx_shift; // {stop_bit(1), data[7:0]}

    always @(posedge clk_sys) begin
        if (rx_wr_pulse && !rx_full)
            rx_fifo[rx_wr_ptr] <= rx_wr_data;
        rx_q <= rx_fifo[rx_rd_ptr];
    end

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            div3        <= 2'd0;
            prescaler   <= DEFAULT_PRESCALER;
            rx_wr_ptr   <= 9'd0;
            rx_rd_ptr   <= 9'd0;
            rx_count    <= 10'd0;
            rx_prime    <= 1'b0;
            rx_state    <= RX_IDLE;
            rx_timer    <= 14'd0;
            rx_bit_idx  <= 3'd0;
            rx_shift    <= 8'd0;
            rx_wr_pulse <= 1'b0;
            rx_wr_data  <= 8'd0;
            frame_err   <= 1'b0;
            tx_busy     <= 1'b0;
            tx_timer    <= 14'd0;
            tx_bits_rem <= 4'd0;
            tx_shift    <= 9'h1ff;
            tx_out      <= 1'b1;
        end else begin
            div3 <= ce_28m ? 2'd0 : (div3 + 2'd1);
            rx_wr_pulse <= 1'b0;

            // RX FIFO pointer & count maintenance.
            // rx_fifo reads the registered rx_rd_ptr directly (short M4K path),
            // so assert rx_prime for 1 clk_sys cycle after a pop or empty write.
            rx_prime <= rx_pop || ((rx_wr_pulse && !rx_full) && (rx_count == 10'd0));
            if (rx_wr_pulse && !rx_full)
                rx_wr_ptr <= rx_wr_ptr + 9'd1;
            if (rx_pop)
                rx_rd_ptr <= rx_rd_ptr + 9'd1;
            case ({(rx_wr_pulse && !rx_full), rx_pop})
                2'b10: rx_count <= rx_count + 10'd1;
                2'b01: rx_count <= rx_count - 10'd1;
                default: ;
            endcase

            // CPU register writes / status read clear
            if (req && !we && reg_sel == 2'd0)
                frame_err <= 1'b0;

            if (req && we) begin
                case (reg_sel)
                    2'd0: begin
                        if (!tx_busy) begin
                            tx_busy     <= 1'b1;
                            tx_out      <= 1'b0; // Start bit
                            tx_shift    <= {1'b1, wdata};
                            tx_bits_rem <= 4'd9; // 8 data + 1 stop
                        end
                    end
                    2'd1: begin
                        if (!wdata[7])
                            prescaler[6:0]  <= wdata[6:0];
                        else
                            prescaler[13:7] <= wdata[6:0];
                    end
                    default: ;
                endcase
            end

            // TX bit shifter (runs on ce_28m)
            // Load the current divider on every idle edge, including the
            // start bit. The CPU port decode only has to start the shifter.
            if (!tx_busy)
                tx_timer <= bit_period;
            else if (ce_28m) begin
                if (tx_timer != 14'd0) begin
                    tx_timer <= tx_timer - 14'd1;
                end else if (tx_bits_rem != 4'd0) begin
                    tx_out      <= tx_shift[0];
                    tx_shift    <= {1'b1, tx_shift[8:1]};
                    tx_bits_rem <= tx_bits_rem - 4'd1;
                    tx_timer    <= bit_period;
                end else begin
                    tx_busy <= 1'b0;
                    tx_out  <= 1'b1;
                end
            end

            // RX bit sampler (runs on ce_28m)
            if (ce_28m) begin
                case (rx_state)
                    RX_IDLE: begin
                        if (!rx_sync1) begin
                            rx_state <= RX_START;
                            rx_timer <= half_period;
                        end
                    end
                    RX_START: begin
                        if (rx_timer != 14'd0) begin
                            rx_timer <= rx_timer - 14'd1;
                        end else if (!rx_sync1) begin
                            rx_state   <= RX_DATA;
                            rx_bit_idx <= 3'd0;
                            rx_timer   <= bit_period;
                        end else begin
                            rx_state <= RX_IDLE; // Glitch rejected
                        end
                    end
                    RX_DATA: begin
                        if (rx_timer != 14'd0) begin
                            rx_timer <= rx_timer - 14'd1;
                        end else begin
                            rx_shift <= {rx_sync1, rx_shift[7:1]};
                            rx_timer <= bit_period;
                            if (rx_bit_idx == 3'd7)
                                rx_state <= RX_STOP;
                            else
                                rx_bit_idx <= rx_bit_idx + 3'd1;
                        end
                    end
                    RX_STOP: begin
                        if (rx_timer != 14'd0) begin
                            rx_timer <= rx_timer - 14'd1;
                        end else begin
                            rx_state <= RX_IDLE;
                            if (rx_sync1) begin
                                rx_wr_pulse <= 1'b1;
                                rx_wr_data  <= rx_shift;
                            end else begin
                                frame_err <= 1'b1;
                            end
                        end
                    end
                endcase
            end
        end
    end

    always @* begin
        case (reg_sel)
            2'd0:    rdata = {3'b000, !tx_busy, frame_err, rx_full, tx_busy, rx_avail};
            2'd1:    rdata = rx_avail ? rx_q : 8'h00;
            2'd2:    rdata = 8'h00;
            default: rdata = 8'hff;
        endcase
    end
endmodule
