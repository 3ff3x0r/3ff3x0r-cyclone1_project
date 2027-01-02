// ZX Spectrum Next Layer 2 (256x192x8bpp) SDRAM scanline prefetch engine.
//
// Uses a single 256x16 M4K ping-pong line buffer (256 pixels x 2 banks,
// 2 pixels per 16-bit SDRAM read) to prefetch the next scanline at ~31% of
// SDRAM bandwidth, leaving ample headroom for 7.16 MHz Turbo and refresh.
//
// Physical SDRAM backing: 0x2C0000..0x2D7FFF (96 KiB = 6 x 16 KiB banks:
// 2 full 48 KiB Layer 2 buffers for tear-free double-buffering).
module layer2_engine (
    input  wire        clk_sys,
    input  wire        rst_n,

    input  wire        l2_enable,
    input  wire [2:0]  l2_active_bank,
    input  wire [7:0]  l2_scroll_x,
    input  wire [7:0]  l2_scroll_y,

    input  wire        ula_px_ce,
    input  wire        ula_line_start,
    input  wire        ula_in_picture,
    input  wire [7:0]  ula_draw_x,
    input  wire        ula_next_pic_line,
    input  wire [7:0]  ula_next_row,

    output reg         l2_rd_req,
    input  wire        l2_rd_accept,
    output reg  [21:0] l2_rd_addr,
    input  wire        l2_rd_valid,
    input  wire [15:0] l2_rd_data16,
    output wire        l2_idle,

    output reg         l2_active_px,
    output reg  [7:0]  l2_pixel
);
    // 256 x 16-bit = 4,096 bits = 1 Cyclone I M4K (two 256-byte scanlines).
    (* ramstyle = "M4K, no_rw_check" *) reg [15:0] line_buf [0:255];

    reg        read_bank;
    reg        fetching;
    reg        rd_pending;
    reg  [6:0] word_idx;
    reg  [2:0] fetch_bank;
    reg  [5:0] fetch_row_lo;

    // 3-stage pipeline for next-scanline Y calculation so timing_id/spectrum_ula
    // never chain combinationally into l2_rd_addr / word_idx at 85.9 MHz.
    reg        next_pic_line_r;
    reg  [7:0] next_row_r;
    reg  [2:0] line_bank_r;
    reg  [7:0] line_scroll_y_r;
    reg  [8:0] y_sum_r;
    reg  [7:0] y_wrapped_r;
    reg  [2:0] start_pipe;
    wire [2:0] next_row_bank = line_bank_r + {1'b0, y_wrapped_r[7:6]};

    wire       write_bank = ~read_bank;
    wire       buf_we = rd_pending && l2_rd_valid;
    wire [7:0] buf_waddr = {write_bank, word_idx};

    // Continuous M4K read ahead of ula_px_ce: ula_draw_x is stable 11 clk_sys
    // cycles before ula_px_ce, so l2_pixel is already registered and valid on
    // the exact ula_px_ce edge alongside ula_color and ula_pal_idx.
    wire [7:0] eff_x = ula_draw_x + l2_scroll_x;
    wire [7:0] buf_raddr = {read_bank, eff_x[7:1]};
    reg  [15:0] buf_q;
    reg         eff_x_odd_r;

    assign l2_idle = !l2_rd_req && !rd_pending;

    always @(posedge clk_sys) begin
        if (buf_we)
            line_buf[buf_waddr] <= l2_rd_data16;
        buf_q <= line_buf[buf_raddr];
        eff_x_odd_r <= eff_x[0];
        l2_pixel <= eff_x_odd_r ? buf_q[15:8] : buf_q[7:0];
        next_pic_line_r <= ula_next_pic_line;
        next_row_r      <= ula_next_row;
        y_sum_r         <= {1'b0, next_row_r} + {1'b0, line_scroll_y_r};
        y_wrapped_r     <= (y_sum_r >= 9'd192) ? (y_sum_r[7:0] - 8'd192) : y_sum_r[7:0];
    end

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            read_bank       <= 1'b0;
            line_bank_r     <= 3'd0;
            line_scroll_y_r <= 8'd0;
            fetching        <= 1'b0;
            rd_pending   <= 1'b0;
            word_idx     <= 7'd0;
            fetch_bank   <= 3'd0;
            fetch_row_lo <= 6'd0;
            start_pipe   <= 3'd0;
            l2_rd_req    <= 1'b0;
            l2_rd_addr   <= 22'h2c0000;
            l2_active_px <= 1'b0;
        end else begin
            l2_active_px <= l2_enable && ula_in_picture;
            start_pipe   <= {start_pipe[1:0], (ula_px_ce && ula_line_start)};

            if (ula_px_ce && ula_line_start) begin
                read_bank       <= ~read_bank;
                line_bank_r     <= l2_active_bank;
                line_scroll_y_r <= l2_scroll_y;
            end

            // Handle SDRAM read handshake (drains cleanly on !l2_enable).
            if (l2_rd_req && l2_rd_accept) begin
                l2_rd_req  <= 1'b0;
                rd_pending <= 1'b1;
                if (!l2_enable)
                    fetching <= 1'b0;
            end else if (!l2_enable) begin
                l2_rd_req <= 1'b0;
                fetching  <= 1'b0;
            end

            if (rd_pending && l2_rd_valid) begin
                rd_pending <= 1'b0;
                if (fetching && l2_enable && (word_idx != 7'd127)) begin
                    word_idx   <= word_idx + 7'd1;
                    l2_rd_req  <= 1'b1;
                    l2_rd_addr <= {5'b10110, fetch_bank, fetch_row_lo, word_idx + 7'd1, 1'b0};
                end else begin
                    fetching <= 1'b0;
                end
            end else if (start_pipe[2] && l2_enable && next_pic_line_r &&
                         !rd_pending && !l2_rd_req) begin
                fetching     <= 1'b1;
                word_idx     <= 7'd0;
                fetch_bank   <= next_row_bank;
                fetch_row_lo <= y_wrapped_r[5:0];
                l2_rd_req    <= 1'b1;
                l2_rd_addr   <= {5'b10110, next_row_bank, y_wrapped_r[5:0], 7'd0, 1'b0};
            end
        end
    end
endmodule
