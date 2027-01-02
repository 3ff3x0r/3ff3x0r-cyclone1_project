`timescale 1ns/1ps
// Compare every visible byte against the original full mirror. Change banks
// between adjacent requests and patch both displayed and prefetched rows.
module screen_scanline_tb;
    reg clk = 0, rst_n = 0, start = 0, we = 0, req = 0, bank = 0;
    always #5 clk = ~clk;
    reg [7:0] row = 0, data = 0;
    reg [12:0] offset = 0;
    reg [21:0] addr = 0;
    wire fetch, idle, valid, ref_valid;
    wire [21:0] fetch_addr;
    wire [7:0] result, ref_result;
    reg [7:0] ram [0:131071];
    reg [15:0] word_data;
    // The old 27-block mux has one more register than the scanline RAM.
    reg prev_valid = 0;
    reg [7:0] prev_data;
    integer delay = 0, tick = 0, words = 0, checked = 0;
    wire accept = delay == 0 && tick % 5 != 0;
    wire reply = delay == 1;

    screen_scanline dut (
        .clk_sys(clk), .rst_n(rst_n), .enable(1'b1), .line_start(start),
        .next_picture(1'b1), .next_row(row), .fetch_req(fetch), .fetch_addr(fetch_addr),
        .fetch_accept(accept), .fetch_valid(reply), .fetch_data(word_data), .idle(idle),
        .write_commit(we), .write_addr(addr), .write_data(data),
        .screen_rd_req(req), .screen_rd_bank7(bank), .screen_rd_offset(offset),
        .screen_rd_valid(valid), .screen_rd_data(result),
        .up_wr_en(1'b0), .up_wr_addr(6'd0), .up_wr_data(8'd0),
        .up_rd_req(1'b0), .up_rd_addr(6'd0),
        .up_rd_data(), .up_rd_cpu_valid()
    );
    screen_mirror reference (
        .clk_sys(clk), .rst_n(rst_n), .write_commit(we), .write_addr(addr), .write_data(data),
        .screen_rd_req(req), .screen_rd_bank7(bank), .screen_rd_offset(offset),
        .screen_rd_valid(ref_valid), .screen_rd_data(ref_result)
    );
    always @(posedge clk) begin
        tick <= tick + 1;
        if (we)
            ram[addr[16:0]] <= data;
        if (fetch && accept) begin
            if (fetch_addr[21:16] != 1 || fetch_addr[14:13] != 2 || fetch_addr[0])
                $fatal(1, "Bad scan address %h", fetch_addr);
            word_data <= {ram[fetch_addr + 1], ram[fetch_addr]};
            delay <= 6 + tick % 11;
            words <= words + 1;
        end else if (delay > 0)
            delay <= delay - 1;
        prev_valid <= valid;
        prev_data <= result;
        if (rst_n && (prev_valid !== ref_valid || (prev_valid && prev_data !== ref_result)))
            $fatal(1, "Row %0d data %h expected %h", row, prev_data, ref_result);
        if (valid)
            checked <= checked + 1;
        if (tick > 300000)
            $fatal(1, "Prefetch stalled");
    end

    integer y, x, b, a, i;
    initial begin
        repeat (3) @(negedge clk);
        rst_n = 1;
        for (i = 0; i < 13824; i = i+1) begin
            we = 1;
            addr = i < 6912 ? 'h14000+i : 'h1c000+i-6912;
            data = $random;
            @(negedge clk);
        end
        we = 0;
        for (y = 0; y < 192; y = y+1) begin
            row = y;
            words = 0;
            start = 1;
            repeat (2) @(negedge clk);
            start = 0;
            // While fetching the next line the current row must stay intact.
            if (y > 0) begin
                req = 1;
                offset = ((y-1) & 192) * 32 + ((y-1) & 7) * 256 + (((y-1) >> 3) & 7) * 32;
                bank = y & 1;
                @(negedge clk);
                req = 0;
            end
            wait (idle);
            repeat (2) @(negedge clk);
            if (words != (y % 8 == 0 ? 64 : 32))
                $fatal(1, "Row %0d read %0d words", y, words);
            for (x = 0; x < 32; x = x+1)
                for (a = 0; a < 2; a = a+1)
                    for (b = 0; b < 2; b = b+1) begin
                        bank = b;
                        offset = a ? 6144 + (y >> 3)*32 + x :
                                     (y & 192)*32 + (y & 7)*256 + ((y >> 3) & 7)*32 + x;
                        req = 1;
                        we = x == (y % 32);
                        addr = (b ? 'h1c000 : 'h14000) + offset;
                        data = $random;
                        @(negedge clk);
                        we = 0;
                    end
            req = 0;
        end
        repeat (4) @(negedge clk);
        if (checked != 192*128 + 191)
            $fatal(1, "Missing cache replies");
        $display("PASS scanline vs mirror: %0d reads, both banks, all rows, write forwarding", checked);
        $finish;
    end
endmodule
