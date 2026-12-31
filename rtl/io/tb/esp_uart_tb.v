`timescale 1ns/1ps
module esp_uart_tb;
    reg clk = 1'b0;
    always #5.82 clk = ~clk; // ~85.909 MHz

    reg        rst_n = 1'b0;
    reg        req = 1'b0;
    reg        we = 1'b0;
    reg  [1:0] reg_sel = 2'd0;
    reg  [7:0] wdata = 8'd0;
    wire [7:0] rdata;
    reg        rx_in = 1'b1;
    wire       tx_out;

    // Use a fast prescaler (8) in sim so 512-byte burst completes quickly.
    esp_uart #(.DEFAULT_PRESCALER(14'd8)) dut (
        .clk_sys(clk), .rst_n(rst_n),
        .req(req), .we(we), .reg_sel(reg_sel),
        .wdata(wdata), .rdata(rdata),
        .rx_in(rx_in), .tx_out(tx_out)
    );

    integer errors = 0;
    integer i;
    reg [7:0] got;

    task io_write(input [1:0] sel, input [7:0] val);
        begin
            @(negedge clk);
            reg_sel = sel;
            wdata   = val;
            we      = 1'b1;
            req     = 1'b1;
            @(posedge clk);
            #1;
            req = 1'b0;
            we  = 1'b0;
        end
    endtask

    task io_read(input [1:0] sel, output [7:0] val);
        begin
            @(negedge clk);
            reg_sel = sel;
            we      = 1'b0;
            req     = 1'b1;
            #1;
            val = rdata;
            @(posedge clk);
            #1;
            req = 1'b0;
            @(posedge clk);
        end
    endtask

    // Drive one 8N1 byte into rx_in at prescaler=8 (24 clk_sys cycles/bit).
    task send_rx_byte(input [7:0] b, input integer bit_clks);
        integer bit_i;
        begin
            rx_in = 1'b0; // start
            repeat (bit_clks) @(posedge clk);
            for (bit_i = 0; bit_i < 8; bit_i = bit_i + 1) begin
                rx_in = b[bit_i];
                repeat (bit_clks) @(posedge clk);
            end
            rx_in = 1'b1; // stop
            repeat (bit_clks) @(posedge clk);
        end
    endtask

    // Capture one 8N1 byte from tx_out at prescaler=8 (24 clk_sys cycles/bit).
    task recv_tx_byte(output [7:0] b, input integer bit_clks);
        integer bit_i;
        integer timeout;
        begin
            b = 8'd0;
            timeout = 0;
            while (tx_out === 1'b1 && timeout < bit_clks * 20) begin
                @(posedge clk);
                timeout = timeout + 1;
            end
            if (tx_out !== 1'b0) begin
                $display("FAIL: TX start bit timeout");
                errors = errors + 1;
            end else begin
                // Advance to middle of bit 0 (1.5 bit times)
                repeat (bit_clks + (bit_clks / 2)) @(posedge clk);
                for (bit_i = 0; bit_i < 8; bit_i = bit_i + 1) begin
                    b[bit_i] = tx_out;
                    repeat (bit_clks) @(posedge clk);
                end
                if (tx_out !== 1'b1) begin
                    $display("FAIL: TX stop bit not high");
                    errors = errors + 1;
                end
            end
        end
    endtask

    reg [7:0] tx_got;

    initial begin
        repeat (6) @(posedge clk);
        rst_n = 1'b1;
        repeat (4) @(posedge clk);

        // 1. Verify idle status (TX empty=1, TX busy=0, RX avail=0)
        io_read(2'd0, got);
        if (got !== 8'h10) begin
            $display("FAIL: idle status expected 0x10 got 0x%02x", got);
            errors = errors + 1;
        end

        // 2. TX test: transmit 0xA5 and verify 8N1 waveform
        fork
            begin
                io_write(2'd0, 8'ha5);
                io_read(2'd0, got);
                if (got[1] !== 1'b1 || got[4] !== 1'b0) begin
                    $display("FAIL: expected tx_busy=1 during TX, status=0x%02x", got);
                    errors = errors + 1;
                end
            end
            begin
                recv_tx_byte(tx_got, 24);
            end
        join
        if (tx_got !== 8'ha5) begin
            $display("FAIL: TX byte expected 0xA5 got 0x%02x", tx_got);
            errors = errors + 1;
        end
        repeat (30) @(posedge clk);

        // 3. RX 512-byte continuous burst without draining (tests full M4K FIFO)
        for (i = 0; i < 512; i = i + 1) begin
            send_rx_byte((i * 37 + 13) & 8'hff, 24);
        end
        repeat (6) @(posedge clk);
        io_read(2'd0, got);
        if (got[0] !== 1'b1 || got[2] !== 1'b1) begin
            $display("FAIL: expected rx_avail=1 and rx_full=1 after 512 bytes, status=0x%02x", got);
            errors = errors + 1;
        end
        for (i = 0; i < 512; i = i + 1) begin
            io_read(2'd1, got);
            if (got !== ((i * 37 + 13) & 8'hff)) begin
                $display("FAIL: RX FIFO[%0d] expected 0x%02x got 0x%02x",
                         i, (i * 37 + 13) & 8'hff, got);
                errors = errors + 1;
            end
        end
        io_read(2'd0, got);
        if (got[0] !== 1'b0 || got[2] !== 1'b0) begin
            $display("FAIL: expected empty FIFO after drain, status=0x%02x", got);
            errors = errors + 1;
        end

        // 4. Prescaler write test (set prescaler = 12 -> 36 clk_sys/bit)
        io_write(2'd1, 8'h0c); // low 7 bits = 12
        io_write(2'd1, 8'h80); // high 7 bits = 0
        send_rx_byte(8'h5c, 36);
        repeat (6) @(posedge clk);
        io_read(2'd1, got);
        if (got !== 8'h5c) begin
            $display("FAIL: prescaler=12 RX expected 0x5C got 0x%02x", got);
            errors = errors + 1;
        end

        // 5. Framing error test (stop bit = 0)
        rx_in = 1'b0;
        repeat (36) @(posedge clk);
        rx_in = 1'b0; // 8 data bits + bad stop bit
        repeat (36 * 9) @(posedge clk);
        rx_in = 1'b1;
        repeat (36) @(posedge clk);
        io_read(2'd0, got);
        if (got[3] !== 1'b1) begin
            $display("FAIL: expected frame_err=1, status=0x%02x", got);
            errors = errors + 1;
        end
        // Status read should have cleared frame_err
        io_read(2'd0, got);
        if (got[3] !== 1'b0) begin
            $display("FAIL: expected frame_err cleared, status=0x%02x", got);
            errors = errors + 1;
        end

        if (errors != 0) begin
            $display("FAIL esp_uart_tb (%0d errors)", errors);
            $finish_and_return(1);
        end
        $display("PASS esp_uart_tb (TX 8N1, 512B M4K RX FIFO burst, prescaler, framing error)");
        $finish;
    end
endmodule
