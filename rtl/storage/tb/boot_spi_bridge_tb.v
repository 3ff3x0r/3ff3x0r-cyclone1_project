`timescale 1ns/1ps

module boot_spi_bridge_tb;
    reg clk_sys = 1'b0;
    always #5 clk_sys = ~clk_sys;

    reg        rst_n = 1'b0;
    reg        boot_overlay = 1'b1;
    reg        sd_owner_boot = 1'b1;
    reg        media_quiesce = 1'b0;
    reg        boot_bus_req = 1'b0;
    reg        boot_bus_io = 1'b0;
    reg        boot_bus_we = 1'b0;
    reg [15:0] boot_bus_addr = 16'h0000;
    reg [7:0]  boot_bus_wdata = 8'h00;
    wire       boot_bus_ready;
    wire [7:0] boot_bus_rdata;

    wire       ctrl_we, ctrl_cs_n, ctrl_fast_clk, tx_start;
    wire [7:0] tx_data, rx_data;
    wire       busy, done, idle, cs_n_reg, fast_clk_reg;
    wire       spi_cs_n, spi_sck, spi_mosi;
    reg        spi_miso = 1'b1;

    boot_spi_bridge dut_bridge (
        .rst_n(rst_n),
        .boot_overlay(boot_overlay),
        .sd_owner_boot(sd_owner_boot),
        .media_quiesce(media_quiesce),
        .boot_bus_req(boot_bus_req),
        .boot_bus_io(boot_bus_io),
        .boot_bus_we(boot_bus_we),
        .boot_bus_addr(boot_bus_addr),
        .boot_bus_wdata(boot_bus_wdata),
        .boot_bus_ready(boot_bus_ready),
        .boot_bus_rdata(boot_bus_rdata),
        .ctrl_we(ctrl_we),
        .ctrl_cs_n(ctrl_cs_n),
        .ctrl_fast_clk(ctrl_fast_clk),
        .tx_start(tx_start),
        .tx_data(tx_data),
        .rx_data(rx_data),
        .busy(busy),
        .cs_n_reg(cs_n_reg),
        .fast_clk_reg(fast_clk_reg)
    );

    raw_spi_master #(
        .INIT_HALF_CYCLES(8'd4),
        .FAST_HALF_CYCLES(8'd2)
    ) dut_spi (
        .clk_sys(clk_sys),
        .rst_n(rst_n),
        .quiesce(media_quiesce),
        .ctrl_we(ctrl_we),
        .ctrl_cs_n(ctrl_cs_n),
        .ctrl_fast_clk(ctrl_fast_clk),
        .tx_start(tx_start),
        .tx_data(tx_data),
        .rx_data(rx_data),
        .busy(busy),
        .done(done),
        .idle(idle),
        .cs_n_reg(cs_n_reg),
        .fast_clk_reg(fast_clk_reg),
        .spi_cs_n(spi_cs_n),
        .spi_sck(spi_sck),
        .spi_mosi(spi_mosi),
        .spi_miso(spi_miso)
    );

    // Simple Mode-0 SPI slave
    reg [7:0] slave_tx = 8'hff;
    reg [7:0] slave_rx = 8'h00;
    reg       prev_sck = 1'b0;
    always @(posedge clk_sys) begin
        if (spi_sck && !prev_sck) begin
            slave_rx <= {slave_rx[6:0], spi_mosi};
        end else if (!spi_sck && prev_sck) begin
            slave_tx <= {slave_tx[6:0], 1'b1};
            spi_miso <= slave_tx[6];
        end
        prev_sck <= spi_sck;
    end

    task check;
        input cond;
        input [8*80-1:0] msg;
        begin
            if (cond !== 1'b1) begin
                $display("FAIL boot_spi_bridge_tb at %0t: %0s", $time, msg);
                $stop;
            end
        end
    endtask

    task tick;
        begin
            @(posedge clk_sys);
            #1;
        end
    endtask

    task io_write;
        input [7:0] port;
        input [7:0] val;
        begin
            @(negedge clk_sys);
            boot_bus_req = 1'b1;
            boot_bus_io = 1'b1;
            boot_bus_we = 1'b1;
            boot_bus_addr = {8'h5a, port};
            boot_bus_wdata = val;
            @(posedge clk_sys);
            while (!boot_bus_ready) @(posedge clk_sys);
            @(negedge clk_sys);
            boot_bus_req = 1'b0;
            boot_bus_io = 1'b0;
            boot_bus_we = 1'b0;
        end
    endtask

    task io_read;
        input [7:0] port;
        output [7:0] val;
        begin
            @(negedge clk_sys);
            boot_bus_req = 1'b1;
            boot_bus_io = 1'b1;
            boot_bus_we = 1'b0;
            boot_bus_addr = {8'ha5, port};
            @(posedge clk_sys);
            while (!boot_bus_ready) @(posedge clk_sys);
            val = boot_bus_rdata;
            @(negedge clk_sys);
            boot_bus_req = 1'b0;
            boot_bus_io = 1'b0;
        end
    endtask

    reg [7:0] rd;

    initial begin
        #100000;
        $display("FAIL boot_spi_bridge_tb timeout");
        $stop;
    end

    initial begin
        rst_n = 1'b0;
        tick; tick;
        rst_n = 1'b1;
        tick;

        // 1. Initial status F2h: fast_clk=0, cs_n=1, busy=0 -> 8'h02
        io_read(8'hf2, rd);
        check(rd === 8'h02, "initial F2h status must be 0x02 (cs_n=1, fast=0, busy=0)");
        check(spi_cs_n === 1'b1 && idle === 1'b1, "initial CS high and idle");

        // 2. Assert CS=0, fast_clk=0 -> F2h=0x00
        io_write(8'hf2, 8'h00);
        io_read(8'hf2, rd);
        check(rd === 8'h00 && spi_cs_n === 1'b0, "F2h write CS=0 slow");

        // 3. Start transfer via F3h write, verify F2h read sees busy=1 immediately,
        //    then F3h read stalls until transfer finishes and returns slave byte.
        slave_tx = 8'h9d;
        spi_miso = slave_tx[7];
        slave_rx = 8'h00;
        io_write(8'hf3, 8'h40);

        io_read(8'hf2, rd);
        check(rd === 8'h01, "F2h must report busy=1 while shifting");

        // Immediately issue F3h read without polling: bridge must stall until !busy
        io_read(8'hf3, rd);
        check(rd === 8'h9d && slave_rx === 8'h40, "F3h stalled read returned exact MISO byte");
        check(!busy, "busy must be 0 after F3h read completes");

        // 4. Switch to fast_clk=1, CS=0 (0x02), verify back-to-back writes stall cleanly
        io_write(8'hf2, 8'h02);
        io_read(8'hf2, rd);
        check(rd === 8'h04, "F2h readback fast_clk=1 cs_n=0");

        slave_tx = 8'h5c;
        spi_miso = slave_tx[7];
        io_write(8'hf3, 8'ha1);
        // Immediately queue F2h write (CS=1, fast=1): must wait until byte completes
        io_write(8'hf2, 8'h03);
        check(spi_cs_n === 1'b1 && slave_rx === 8'ha1, "F2h write waited for F3h byte before raising CS");
        io_read(8'hf3, rd);
        check(rd === 8'h5c, "rx_data preserved after CS raised");

        // 5. Isolation outside boot_overlay
        @(negedge clk_sys);
        boot_overlay = 1'b0;
        boot_bus_req = 1'b1;
        boot_bus_io = 1'b1;
        boot_bus_we = 1'b0;
        boot_bus_addr = 16'h00f2;
        #1;
        check(boot_bus_ready === 1'b0 && boot_bus_rdata === 8'hff, "isolated when boot_overlay=0");
        boot_bus_req = 1'b0;
        boot_overlay = 1'b1;
        tick;

        // 6. Quiesce drains busy byte and lets CPU retire F3h read without deadlock
        io_write(8'hf2, 8'h02);
        slave_tx = 8'h33;
        spi_miso = slave_tx[7];
        io_write(8'hf3, 8'h77);
        @(negedge clk_sys);
        media_quiesce = 1'b1;
        boot_bus_req = 1'b1;
        boot_bus_io = 1'b1;
        boot_bus_we = 1'b0;
        boot_bus_addr = 16'h00f3;
        #1;
        check(boot_bus_ready === 1'b1, "quiesce must retire pending F3h CPU read");
        tick;
        @(negedge clk_sys);
        boot_bus_req = 1'b0;
        while (!idle) tick;
        check(slave_rx === 8'h77 && rx_data === 8'h33, "active byte finished cleanly under quiesce");

        $display("PASS boot_spi_bridge_tb (F2h/F3h control, busy poll, auto-stall, isolation, quiesce)");
        $finish;
    end
endmodule
