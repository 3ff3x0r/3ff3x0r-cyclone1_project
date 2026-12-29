// Fixed test vectors for a standard 640 KiB TRD. The byte stream comes
// from the physical address offered to a one-outstanding read model.
`timescale 1ns/1ps
module beta_disk_tb;
    reg clk = 0;
    always #5 clk = ~clk;
    reg rst_n = 0, enabled = 0, quiesce = 0;
    reg req = 0, we = 0;
    reg [2:0] port = 0;
    reg [7:0] wdata = 0;
    wire [7:0] rdata;
    wire rd_req, idle;
    wire [21:0] addr;
    reg rd_valid = 0;
    reg [7:0] rd_data = 0;
    reg allow = 1;
    reg [2:0] latency = 0;
    wire accept = allow && latency == 0;
    integer reads = 0;
    reg [21:0] expected;
    beta_disk dut (
        .clk_sys(clk), .rst_n(rst_n), .ce_cpu(1'b1),
        .enabled(enabled), .media_quiesce(quiesce),
        .disk_req(req), .disk_we(we), .disk_reg(port),
        .disk_wdata(wdata), .disk_rdata(rdata),
        .rd_req(rd_req), .rd_addr(addr), .rd_accept(accept),
        .rd_valid(rd_valid), .rd_data(rd_data), .idle(idle)
    );

    always @(posedge clk) begin
        rd_valid <= latency == 1;
        if (latency != 0)
            latency <= latency - 1'b1;
        if (rd_req) begin
            if (quiesce || !enabled || idle || rd_valid || latency != 0 ||
                addr !== expected || addr < 22'h060000 || addr >= 22'h100000)
                $fatal(1, "Bad disk request %h expected %h", addr, expected);
            if (accept) begin
                latency <= 7;
                reads <= reads + 1;
                rd_data <= addr[7:0] ^ 8'ha5;
                expected <= expected + 1'b1;
            end
        end
    end

    task write_port;
        input [2:0] index;
        input [7:0] value;
        begin
            @(negedge clk);
            port = index;
            req = 1;
            we = 1;
            wdata = value;
            @(negedge clk);
            req = 0;
            we = 0;
            @(negedge clk);
        end
    endtask

    task read_port;
        input [2:0] index;
        input [7:0] value;
        input [7:0] mask;
        begin
            @(negedge clk);
            port = index;
            req = 1;
            #1;
            if ((rdata & mask) !== value)
                $fatal(1, "Register %d expected %h (mask %h), got %h", index, value, mask, rdata);
            @(negedge clk);
            req = 0;
            @(negedge clk);
        end
    endtask

    task read_byte;
        input [7:0] value;
        begin
            port = 4;
            #1;
            wait (rdata[6] === 1'b1 || rdata[7] === 1'b1);
            read_port(4, 8'h7f, 8'hff);
            read_port(3, value, 8'hff);
        end
    endtask

    task finish_command;
        input [7:0] status;
        begin
            port = 4;
            #1;
            wait (rdata[7] === 1'b1);
            read_port(4, 8'hbf, 8'hff);
            read_port(0, status, 8'hfd); // index is free running
            read_port(4, 8'h3f, 8'hff);
        end
    endtask

    integer i;
    initial begin
        repeat (3) @(negedge clk);
        rst_n = 1;
        write_port(0, 8'h80);
        if (!idle) $fatal(1, "Unmounted disk read");
        enabled = 1;
        write_port(4, 8'h18);
        write_port(0, 8'h80);
        if (!idle) $fatal(1, "Read during Beta reset");
        write_port(4, 8'h1c); // A, side zero
        write_port(0, 8'h00);
        finish_command(8'h44);
        write_port(0, 8'hc0);
        read_byte(0);
        read_byte(0);
        read_byte(1);
        read_byte(1);
        // crc_hqx(bytes.fromhex("a1a1a1fe00000101"), 0xffff)
        read_byte(8'hfa);
        read_byte(8'h0c);
        finish_command(0);
        read_port(2, 0, 8'hff);

        // Check out-of-range and write-protected command responses.
        write_port(0, 8'h80);
        finish_command(8'h10);
        write_port(2, 17);
        write_port(0, 8'h80);
        finish_command(8'h10);
        write_port(2, 1);
        write_port(0, 8'ha0);
        finish_command(8'h40);
        write_port(0, 8'hf0);
        finish_command(8'h40);
        write_port(4, 8'h1d); // drive B is empty
        write_port(0, 8'h80);
        finish_command(8'h80);
        write_port(4, 8'h1c);
        write_port(0, 8'h8a); // compare to the wrong side
        finish_command(8'h10);
        if (reads != 0) $fatal(1, "Unexpected memory access");

        expected = 22'h060000;
        allow = 0;
        write_port(0, 8'h80);
        read_port(0, 1, 8'hff);
        repeat (8) @(negedge clk);
        if (!rd_req) $fatal(1, "Offer withdrawn before acceptance");
        allow = 1;
        for (i = 0; i < 256; i = i + 1)
            read_byte(i[7:0] ^ 8'ha5);
        finish_command(0);

        write_port(0, 8'h50); // step in and update
        finish_command(8'h40);
        read_port(1, 1, 8'hff);
        write_port(0, 8'h70); // step out and update
        finish_command(8'h44);
        write_port(3, 8'd79);
        write_port(0, 8'h14);
        finish_command(8'h40);
        read_port(1, 79, 8'hff);
        write_port(4, 8'h0c); // side 1
        write_port(2, 15);
        expected = 22'h0ffe00;
        write_port(0, 8'h90);
        for (i = 0; i < 512; i = i + 1)
            read_byte(i[7:0] ^ 8'ha5);
        finish_command(8'h10); // sector 17 is beyond the track
        read_port(2, 17, 8'hff);

        write_port(2, 16);
        expected = 22'h0fff00;
        write_port(0, 8'h80);
        wait (latency != 0);
        write_port(0, 8'hd8);
        if (idle) $fatal(1, "Force interrupt lost an outstanding read");
        finish_command(8'h40);
        wait (idle);
        expected = 22'h0fff00;
        write_port(0, 8'h80);
        wait (latency != 0);
        @(negedge clk);
        quiesce = 1;
        while (!rd_valid) begin
            if (idle) $fatal(1, "Quiesce failed to drain read");
            @(negedge clk);
        end
        @(negedge clk);
        if (!idle || reads != 770) $fatal(1, "Unexpected read count %d", reads);
        quiesce = 0;
        read_port(4, 8'h3f, 8'hff);
        $display("PASS Beta Disk read-only TRD, both sides, WP, seek, multi-read, address CRC and drain");
        $finish;
    end
    initial #2000000 $fatal(1, "Timeout waiting for Beta Disk");
endmodule
