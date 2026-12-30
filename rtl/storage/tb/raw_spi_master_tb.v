`timescale 1ns/1ps

module raw_spi_master_tb;
    // Production parameters: 85.909 MHz / (2*108) = 397.7 kHz, / (2*2) = 21.48 MHz
    localparam [7:0] INIT_DIV = 8'd108;
    localparam [7:0] FAST_DIV = 8'd2;

    reg clk_sys = 1'b0;
    always #5 clk_sys = ~clk_sys;

    reg        rst_n = 1'b0;
    reg        quiesce = 1'b0;
    reg        ctrl_we = 1'b0;
    reg        ctrl_cs_n = 1'b1;
    reg        ctrl_fast_clk = 1'b0;
    reg        tx_start = 1'b0;
    reg  [7:0] tx_data = 8'hff;
    wire [7:0] rx_data;
    wire       busy;
    wire       done;
    wire       idle;
    wire       cs_n_reg;
    wire       fast_clk_reg;
    wire       spi_cs_n;
    wire       spi_sck;
    wire       spi_mosi;
    reg        spi_miso = 1'b1;

    raw_spi_master #(
        .INIT_HALF_CYCLES(INIT_DIV),
        .FAST_HALF_CYCLES(FAST_DIV)
    ) dut (
        .clk_sys(clk_sys),
        .rst_n(rst_n),
        .quiesce(quiesce),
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

    // Behavioral Mode-0 SPI slave:
    //   - Drives MSB on MISO when loaded or on SCK falling edge
    //   - Samples MOSI on SCK rising edge
    reg [7:0] slave_tx = 8'hff;
    reg [7:0] slave_rx = 8'h00;
    integer   slave_bits = 0;
    integer   sck_rise_cycles = 0;
    integer   prev_sck_rise = 0;
    integer   measured_period = 0;
    integer   cycle_count = 0;
    reg       prev_sck = 1'b0;

    always @(posedge clk_sys) begin
        cycle_count <= cycle_count + 1;
        if (spi_sck && !prev_sck) begin
            // Rising edge of SCK: slave samples MOSI
            slave_rx <= {slave_rx[6:0], spi_mosi};
            slave_bits <= slave_bits + 1;
            if (prev_sck_rise != 0)
                measured_period <= cycle_count - prev_sck_rise;
            prev_sck_rise <= cycle_count;
            sck_rise_cycles <= sck_rise_cycles + 1;
        end else if (!spi_sck && prev_sck) begin
            // Falling edge of SCK: slave shifts out next MISO bit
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
                $display("FAIL at %0t: %0s", $time, msg);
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

    task set_ctrl;
        input cs_n_val;
        input fast_val;
        begin
            @(negedge clk_sys);
            ctrl_we       = 1'b1;
            ctrl_cs_n     = cs_n_val;
            ctrl_fast_clk = fast_val;
            tick;
            @(negedge clk_sys);
            ctrl_we = 1'b0;
        end
    endtask

    task xfer_byte;
        input [7:0] master_out;
        input [7:0] slave_out;
        input integer expected_period;
        begin
            // Preload Mode-0 slave MISO with bit 7 before first rising edge
            slave_tx = slave_out;
            spi_miso = slave_out[7];
            slave_rx = 8'h00;
            slave_bits = 0;
            prev_sck_rise = 0;
            measured_period = 0;

            @(negedge clk_sys);
            tx_data  = master_out;
            tx_start = 1'b1;
            tick;
            @(negedge clk_sys);
            tx_start = 1'b0;

            check(busy === 1'b1, "busy must assert immediately on tx_start");
            check(idle === 1'b0, "idle must drop while shifting");
            check(spi_mosi === master_out[7], "MOSI must present MSB before first SCK rising edge");
            check(spi_sck === 1'b0, "SCK must remain low before first half-period");

            // Attempt illegal mid-byte control write and re-trigger: both must be ignored
            ctrl_we = 1'b1;
            ctrl_cs_n = ~cs_n_reg;
            ctrl_fast_clk = ~fast_clk_reg;
            tx_start = 1'b1;
            tx_data = 8'h00;
            tick;
            @(negedge clk_sys);
            ctrl_we = 1'b0;
            tx_start = 1'b0;

            while (!done) tick;

            check(busy === 1'b0, "busy must deassert when done pulses");
            check(idle === 1'b0, "idle must stay low during 1-cycle done pulse");
            check(spi_sck === 1'b0, "SCK must return to Mode-0 idle low");
            check(spi_mosi === 1'b1, "MOSI must park high after byte");
            check(slave_bits == 8, "exactly 8 SCK rising edges per byte");
            check(slave_rx === master_out, "slave did not receive expected MOSI byte");
            check(rx_data === slave_out, "master did not capture expected MISO byte");
            check(measured_period == expected_period, "SCK period mismatch");

            tick;
            check(done === 1'b0, "done must be a single-cycle pulse");
            check(idle === 1'b1, "idle must assert on cycle after done");
        end
    endtask

    initial begin
        #500000;
        $display("FAIL: raw_spi_master_tb timeout");
        $stop;
    end

    initial begin
        // 1. Reset state verification
        rst_n = 1'b0;
        tick;
        tick;
        check(spi_cs_n === 1'b1 && cs_n_reg === 1'b1, "reset CS_n must be high");
        check(spi_sck === 1'b0, "reset SCK must be low");
        check(spi_mosi === 1'b1, "reset MOSI must be high");
        check(fast_clk_reg === 1'b0, "reset clock mode must be slow init");
        check(busy === 1'b0 && done === 1'b0 && idle === 1'b1, "reset status flags");
        check(rx_data === 8'hff, "reset rx_data must be FFh");

        @(negedge clk_sys);
        rst_n = 1'b1;
        tick;

        // 2. SD power-up dummy clocks with CS_n = 1 at slow init rate (~398 kHz, 216 cycles/bit)
        xfer_byte(8'hff, 8'hff, 216);
        check(spi_cs_n === 1'b1, "CS_n must stay high during init dummy clocks");

        // 3. Assert CS_n = 0 at slow init rate, verify full-duplex CMD0 byte + response
        set_ctrl(1'b0, 1'b0);
        check(spi_cs_n === 1'b0 && cs_n_reg === 1'b0 && fast_clk_reg === 1'b0,
              "CS_n asserted low in slow mode");
        xfer_byte(8'h40, 8'h01, 216);
        xfer_byte(8'h95, 8'ha5, 216);

        // 4. Switch to fast transfer rate (~21.48 MHz, 4 cycles/bit) and verify back-to-back bytes
        set_ctrl(1'b0, 1'b1);
        check(spi_cs_n === 1'b0 && fast_clk_reg === 1'b1, "fast clock mode latched");
        xfer_byte(8'h51, 8'h00, 4);
        xfer_byte(8'hfe, 8'h5a, 4);
        xfer_byte(8'h00, 8'h81, 4);
        xfer_byte(8'hff, 8'h3c, 4);

        // 5. Simultaneous ctrl_we + tx_start on idle edge (DivMMC-style quick switch)
        slave_tx = 8'hc3;
        spi_miso = 1'b1;
        slave_rx = 8'h00;
        slave_bits = 0;
        prev_sck_rise = 0;
        measured_period = 0;
        @(negedge clk_sys);
        ctrl_we = 1'b1;
        ctrl_cs_n = 1'b1;
        ctrl_fast_clk = 1'b1;
        tx_start = 1'b1;
        tx_data = 8'h55;
        tick;
        @(negedge clk_sys);
        ctrl_we = 1'b0;
        tx_start = 1'b0;
        check(spi_cs_n === 1'b1, "simultaneous ctrl_we must update CS_n");
        while (!done) tick;
        check(slave_rx === 8'h55 && rx_data === 8'hc3 && measured_period == 4,
              "simultaneous ctrl_we + tx_start transfer");
        tick;

        // 6. Quiesce blocks new transfers and control updates, but finishes an active byte cleanly
        set_ctrl(1'b0, 1'b1);
        @(negedge clk_sys);
        quiesce = 1'b1;
        ctrl_we = 1'b1;
        ctrl_cs_n = 1'b1;
        tx_start = 1'b1;
        tx_data = 8'h12;
        tick;
        @(negedge clk_sys);
        ctrl_we = 1'b0;
        tx_start = 1'b0;
        check(!busy && idle && spi_cs_n === 1'b0, "quiesce must block new starts and ctrl updates");

        // Start a byte, assert quiesce mid-byte, verify clean completion
        @(negedge clk_sys);
        quiesce = 1'b0;
        slave_tx = 8'h69;
        spi_miso = 1'b0;
        slave_rx = 8'h00;
        slave_bits = 0;
        tx_data = 8'h96;
        tx_start = 1'b1;
        tick;
        @(negedge clk_sys);
        tx_start = 1'b0;
        quiesce = 1'b1;
        while (!done) tick;
        check(slave_rx === 8'h96 && rx_data === 8'h69, "mid-byte quiesce must finish active byte");
        tick;
        check(idle === 1'b1, "must report idle after quiesced byte completes");

        $display("PASS raw_spi_master_tb (slow 397.7kHz, fast 21.48MHz, Mode-0 full-duplex, quiesce)");
        $finish;
    end
endmodule
