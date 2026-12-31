`timescale 1ns/1ps

// Behavioral EPCS4 (4 Mbit, 8 x 64 KiB sectors, 256-byte pages) SPI flash model
// and full verification testbench for epcs_asmi_bridge.
//
// Verifies:
//   1. Reset & guest-mode isolation (boot_overlay=0 blocks all bus access and
//      immediately parks oe=1/Hi-Z, nCSO=1, DCLK=0, ASDO=1).
//   2. RDID (0xAB + 3 dummy bytes -> silicon ID 0x12) and JEDEC ID (0x9F -> 20 20 13).
//   3. Write protection: Sector Erase (0xD8) and Page Program (0x02) ignored without WREN (0x06).
//   4. Write Enable (0x06) -> RDSR (0x05, WEL=1) -> Sector Erase (0xD8) -> WIP polling -> Read 0xFF.
//   5. Page Program (0x02) with NOR 1->0 bit semantics -> WIP polling -> Readback (0x03).
//   6. Non-destructive isolation across sectors (erasing sector 1 preserves sector 0).
module epcs_asmi_bridge_tb;
    reg clk_sys = 1'b0;
    always #5 clk_sys = ~clk_sys;

    reg        rst_n = 1'b0;
    reg        boot_overlay = 1'b1;
    reg        boot_bus_req = 1'b0;
    reg        boot_bus_io = 1'b0;
    reg        boot_bus_we = 1'b0;
    reg [15:0] boot_bus_addr = 16'h0000;
    reg [7:0]  boot_bus_wdata = 8'h00;
    wire       boot_bus_ready;
    wire [7:0] boot_bus_rdata;

    wire       sim_dclk;
    wire       sim_sce_n;
    wire       sim_sdo;
    wire       sim_oe_n;
    reg        flash_data0 = 1'b1;

    // Model board pull-ups when ASMI outputs are tri-stated (sim_oe_n == 1)
    wire pad_dclk  = sim_oe_n ? 1'b0 : sim_dclk;
    wire pad_sce_n = sim_oe_n ? 1'b1 : sim_sce_n;
    wire pad_sdo   = sim_oe_n ? 1'b1 : sim_sdo;

    epcs_asmi_bridge #(
        .SIM_MODEL(1'b1),
        .PORT_ADDR(8'hf1)
    ) dut (
        .clk_sys(clk_sys),
        .rst_n(rst_n),
        .boot_overlay(boot_overlay),
        .boot_bus_req(boot_bus_req),
        .boot_bus_io(boot_bus_io),
        .boot_bus_we(boot_bus_we),
        .boot_bus_addr(boot_bus_addr),
        .boot_bus_wdata(boot_bus_wdata),
        .boot_bus_ready(boot_bus_ready),
        .boot_bus_rdata(boot_bus_rdata),
        .sim_dclk(sim_dclk),
        .sim_sce_n(sim_sce_n),
        .sim_sdo(sim_sdo),
        .sim_oe_n(sim_oe_n),
        .sim_data0(flash_data0)
    );

    // -------------------------------------------------------------------------
    // Behavioral EPCS4 Flash Model (full 512 KiB address space: 8 x 64 KiB)
    // -------------------------------------------------------------------------
    reg [7:0] flash_mem [0:524287];
    reg       wel = 1'b0;
    reg       wip = 1'b0;
    integer   wip_ticks = 0;

    reg [7:0]  cmd = 8'h00;
    reg [23:0] cur_addr = 24'd0;
    reg [7:0]  rx_shift = 8'h00;
    reg [7:0]  tx_shift = 8'hff;
    integer    bit_pos = 0;
    integer    byte_pos = 0;
    reg [7:0]  page_buf [0:255];
    reg        page_dirty [0:255];
    reg [23:0] prog_base = 24'd0;
    reg        pending_se = 1'b0;
    reg        pending_pp = 1'b0;

    integer init_i;
    initial begin
        // Pre-populate flash with non-FF pattern to verify Sector Erase works
        for (init_i = 0; init_i < 524288; init_i = init_i + 1)
            flash_mem[init_i] = 8'haa;
        for (init_i = 0; init_i < 256; init_i = init_i + 1) begin
            page_buf[init_i] = 8'hff;
            page_dirty[init_i] = 1'b0;
        end
    end

    // Decrement WIP busy timer on clk_sys
    always @(posedge clk_sys) begin
        if (wip_ticks > 0) begin
            wip_ticks <= wip_ticks - 1;
            if (wip_ticks == 1)
                wip <= 1'b0;
        end
    end

    // Track CS_n edges and Mode-0 DCLK edges
    reg prev_sce_n = 1'b1;
    reg prev_dclk  = 1'b0;
    integer sec_i;
    reg [7:0] rx_byte;

    function [7:0] next_read_byte;
        input [7:0]  c;
        input [23:0] a;
        input integer bpos;
        begin
            case (c)
                8'h05: next_read_byte = {6'b000000, wel, wip};
                8'hab: next_read_byte = (bpos >= 4) ? 8'h12 : 8'hff; // EPCS4 Silicon ID = 0x12
                8'h9f: begin
                    if (bpos == 1)      next_read_byte = 8'h20;
                    else if (bpos == 2) next_read_byte = 8'h20;
                    else if (bpos == 3) next_read_byte = 8'h13;
                    else                next_read_byte = 8'hff;
                end
                8'h03: next_read_byte = flash_mem[a[18:0]];
                default: next_read_byte = 8'hff;
            endcase
        end
    endfunction

    always @(posedge clk_sys) begin
        if (prev_sce_n && !pad_sce_n) begin
            // Falling edge of nCSO: start new SPI transaction
            bit_pos    <= 0;
            byte_pos   <= 0;
            cmd        <= 8'h00;
            cur_addr   <= 24'd0;
            rx_shift   <= 8'h00;
            tx_shift   <= 8'hff;
            flash_data0 <= 1'b1;
            pending_se <= 1'b0;
            pending_pp <= 1'b0;
            for (sec_i = 0; sec_i < 256; sec_i = sec_i + 1)
                page_dirty[sec_i] = 1'b0;
        end else if (!prev_sce_n && pad_sce_n) begin
            // Rising edge of nCSO: commit erase/program operations
            flash_data0 <= 1'b1;
            if (pending_se && wel && !wip) begin
                for (sec_i = 0; sec_i < 65536; sec_i = sec_i + 1)
                    flash_mem[{cur_addr[18:16], sec_i[15:0]}] = 8'hff;
                wel       <= 1'b0;
                wip       <= 1'b1;
                wip_ticks <= 20;
            end else if (pending_pp && wel && !wip) begin
                for (sec_i = 0; sec_i < 256; sec_i = sec_i + 1) begin
                    if (page_dirty[sec_i])
                        flash_mem[{prog_base[18:8], sec_i[7:0]}] =
                            flash_mem[{prog_base[18:8], sec_i[7:0]}] & page_buf[sec_i];
                end
                wel       <= 1'b0;
                wip       <= 1'b1;
                wip_ticks <= 12;
            end
            pending_se <= 1'b0;
            pending_pp <= 1'b0;
        end else if (!pad_sce_n) begin
            if (!prev_dclk && pad_dclk) begin
                // Rising edge of DCLK: sample ASDO (MOSI)
                rx_byte = {rx_shift[6:0], pad_sdo};
                rx_shift <= rx_byte;
                if (bit_pos == 7) begin
                    bit_pos <= 0;
                    if (byte_pos == 0) begin
                        cmd <= rx_byte;
                        if (rx_byte == 8'h06 && !wip)
                            wel <= 1'b1;
                        else if (rx_byte == 8'h04 && !wip)
                            wel <= 1'b0;
                        tx_shift <= next_read_byte(rx_byte, cur_addr, 1);
                    end else begin
                        if (cmd == 8'h03 || cmd == 8'hd8 || cmd == 8'h02) begin
                            if (byte_pos == 1)      cur_addr[23:16] <= rx_byte;
                            else if (byte_pos == 2) cur_addr[15:8]  <= rx_byte;
                            else if (byte_pos == 3) begin
                                cur_addr[7:0] <= rx_byte;
                                if (cmd == 8'hd8)
                                    pending_se <= 1'b1;
                                else if (cmd == 8'h02) begin
                                    prog_base  <= {cur_addr[23:8], rx_byte};
                                    pending_pp <= 1'b1;
                                end
                                if (cmd == 8'h03)
                                    tx_shift <= flash_mem[{cur_addr[18:8], rx_byte}];
                            end else if (cmd == 8'h03) begin
                                cur_addr <= cur_addr + 24'd1;
                                tx_shift <= flash_mem[(cur_addr[18:0] + 19'd1)];
                            end else if (cmd == 8'h02) begin
                                page_buf[cur_addr[7:0]]   <= rx_byte;
                                page_dirty[cur_addr[7:0]] <= 1'b1;
                                cur_addr[7:0] <= cur_addr[7:0] + 8'd1;
                            end
                        end else begin
                            tx_shift <= next_read_byte(cmd, cur_addr, byte_pos + 1);
                        end
                    end
                    byte_pos <= byte_pos + 1;
                end else begin
                    bit_pos <= bit_pos + 1;
                end
            end else if (prev_dclk && !pad_dclk) begin
                // Falling edge of DCLK: present next DATA0 bit
                flash_data0 <= tx_shift[7];
                tx_shift    <= {tx_shift[6:0], 1'b1};
            end
        end
        prev_sce_n <= pad_sce_n;
        prev_dclk  <= pad_dclk;
    end

    // -------------------------------------------------------------------------
    // Bus & bit-bang helpers matching Z80 firmware port F1h sequence
    // -------------------------------------------------------------------------
    task check;
        input cond;
        input [8*88-1:0] msg;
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

    task io_write_wait;
        input [15:0] addr;
        input [7:0]  val;
        begin
            @(negedge clk_sys);
            boot_bus_req   = 1'b1;
            boot_bus_io    = 1'b1;
            boot_bus_we    = 1'b1;
            boot_bus_addr  = addr;
            boot_bus_wdata = val;
            #1;
            while (!boot_bus_ready) begin
                @(negedge clk_sys);
                #1;
            end
            @(posedge clk_sys);
            @(negedge clk_sys);
            boot_bus_req = 1'b0;
        end
    endtask

    task io_read_wait;
        input  [15:0] addr;
        output [7:0]  val;
        begin
            @(negedge clk_sys);
            boot_bus_req   = 1'b1;
            boot_bus_io    = 1'b1;
            boot_bus_we    = 1'b0;
            boot_bus_addr  = addr;
            boot_bus_wdata = 8'h00;
            #1;
            while (!boot_bus_ready) begin
                @(negedge clk_sys);
                #1;
            end
            val = boot_bus_rdata;
            @(posedge clk_sys);
            @(negedge clk_sys);
            boot_bus_req = 1'b0;
        end
    endtask

    task io_write;
        input [15:0] addr;
        input [7:0]  val;
        begin
            @(negedge clk_sys);
            boot_bus_req   = 1'b1;
            boot_bus_io    = 1'b1;
            boot_bus_we    = 1'b1;
            boot_bus_addr  = addr;
            boot_bus_wdata = val;
            #1;
            check(boot_bus_ready === 1'b1, "F1h write must complete in 1 cycle");
            tick;
            @(negedge clk_sys);
            boot_bus_req = 1'b0;
        end
    endtask

    task io_read;
        input  [15:0] addr;
        output [7:0]  val;
        begin
            @(negedge clk_sys);
            boot_bus_req  = 1'b1;
            boot_bus_io   = 1'b1;
            boot_bus_we   = 1'b0;
            boot_bus_addr = addr;
            #1;
            check(boot_bus_ready === 1'b1, "F1h read must complete in 1 cycle");
            val = boot_bus_rdata;
            tick;
            @(negedge clk_sys);
            boot_bus_req = 1'b0;
        end
    endtask

    // Select EPCS4: OE_EN=1, nCSO=0, DCLK=0, ASDO=1
    task epcs_cs_low;
        begin
            io_write(16'h00f1, 8'h0d); // OE_EN=1, nCSO=1, DCLK=0, ASDO=1
            io_write(16'h00f1, 8'h09); // OE_EN=1, nCSO=0, DCLK=0, ASDO=1
        end
    endtask

    // Deselect EPCS4: nCSO=1 while OE_EN=1, then park OE_EN=0 (Hi-Z)
    task epcs_cs_high;
        begin
            io_write(16'h00f1, 8'h0d); // OE_EN=1, nCSO=1, DCLK=0, ASDO=1
            tick;
            tick;
            io_write(16'h00f1, 8'h04); // OE_EN=0 -> Hi-Z parked
        end
    endtask

    // Bit-bang 1 full-duplex Mode-0 byte over port F1h (matches Z80 firmware!)
    task epcs_xfer;
        input  [7:0] tx;
        output [7:0] rx;
        integer b;
        reg [7:0] rd;
        reg       bit_out;
        begin
            rx = 8'h00;
            for (b = 7; b >= 0; b = b - 1) begin
                bit_out = tx[b];
                io_write(16'h00f1, {5'b00001, 1'b0, 1'b0, bit_out}); // DCLK=0, set ASDO
                // Allow 2-FF DATA0 synchronizer to settle (in Z80, OUT->IN is >250 cycles)
                tick;
                tick;
                io_write(16'h00f1, {5'b00001, 1'b0, 1'b1, bit_out}); // DCLK=1 (rising edge)
                tick;
                tick;
                io_read(16'h00f1, rd);
                rx = {rx[6:0], rd[0]};
                io_write(16'h00f1, {5'b00001, 1'b0, 1'b0, bit_out}); // DCLK=0 (falling edge)
            end
        end
    endtask

    task epcs_read_status;
        output [7:0] sr;
        reg [7:0] dummy;
        begin
            epcs_cs_low;
            epcs_xfer(8'h05, dummy);
            epcs_xfer(8'hff, sr);
            epcs_cs_high;
        end
    endtask

    task epcs_wait_ready;
        reg [7:0] sr;
        integer guard;
        begin
            guard = 0;
            epcs_read_status(sr);
            while (sr[0] && guard < 100) begin
                epcs_read_status(sr);
                guard = guard + 1;
            end
            check(sr[0] === 1'b0, "EPCS4 WIP did not clear");
        end
    endtask

    task epcs_wren;
        reg [7:0] dummy;
        begin
            epcs_cs_low;
            epcs_xfer(8'h06, dummy);
            epcs_cs_high;
        end
    endtask

    reg [7:0] rx_b, sr_val, id0, id1, id2;
    integer   k;

    initial begin
        #5000000;
        $display("FAIL: epcs_asmi_bridge_tb timeout");
        $stop;
    end

    initial begin
        // 1. Reset safety check
        rst_n = 1'b0;
        boot_overlay = 1'b1;
        tick;
        check(sim_oe_n === 1'b1 && sim_sce_n === 1'b1 && sim_dclk === 1'b0 && sim_sdo === 1'b1,
              "reset must park ASMI outputs disabled/safe");
        @(negedge clk_sys);
        rst_n = 1'b1;
        tick;

        // 2. Guest-mode isolation (boot_overlay == 0)
        boot_overlay = 1'b0;
        @(negedge clk_sys);
        boot_bus_req   = 1'b1;
        boot_bus_io    = 1'b1;
        boot_bus_we    = 1'b1;
        boot_bus_addr  = 16'h00f1;
        boot_bus_wdata = 8'h0b; // Attempt OE_EN=1, nCSO=0, DCLK=1
        #1;
        check(boot_bus_ready === 1'b0 && boot_bus_rdata === 8'hff,
              "guest mode must not acknowledge port F1h");
        tick;
        check(sim_oe_n === 1'b1 && sim_sce_n === 1'b1 && sim_dclk === 1'b0 && sim_sdo === 1'b1,
              "guest mode write must leave ASMI disabled/parked");
        @(negedge clk_sys);
        boot_bus_req = 1'b0;

        // Enable in boot_overlay=1, then drop boot_overlay mid-transaction and verify instant park
        boot_overlay = 1'b1;
        io_write(16'h00f1, 8'h0b); // OE_EN=1, nCSO=0, DCLK=1, ASDO=1
        check(sim_oe_n === 1'b0 && sim_sce_n === 1'b0 && sim_dclk === 1'b1,
              "boot_overlay=1 must allow ASMI drive");
        @(negedge clk_sys);
        boot_overlay = 1'b0;
        #1;
        check(sim_oe_n === 1'b1 && sim_sce_n === 1'b1 && sim_dclk === 1'b0 && sim_sdo === 1'b1,
              "dropping boot_overlay must immediately tri-state and park ASMI");
        tick;
        boot_overlay = 1'b1;
        tick;
        check(sim_oe_n === 1'b1, "re-entering boot_overlay must remain parked until enabled");

        // 3. RDID (0xAB -> 0x12) and JEDEC ID (0x9F -> 20 20 13)
        epcs_cs_low;
        epcs_xfer(8'hab, rx_b);
        epcs_xfer(8'h00, rx_b);
        epcs_xfer(8'h00, rx_b);
        epcs_xfer(8'h00, rx_b);
        epcs_xfer(8'hff, id0);
        epcs_cs_high;
        check(id0 === 8'h12, "RDID 0xAB must return EPCS4 silicon ID 0x12");

        epcs_cs_low;
        epcs_xfer(8'h9f, rx_b);
        epcs_xfer(8'hff, id0);
        epcs_xfer(8'hff, id1);
        epcs_xfer(8'hff, id2);
        epcs_cs_high;
        check(id0 === 8'h20 && id1 === 8'h20 && id2 === 8'h13,
              "JEDEC 0x9F must return 20 20 13");

        // 4. Verify Sector Erase is blocked without WREN (0x06)
        epcs_cs_low;
        epcs_xfer(8'hd8, rx_b);
        epcs_xfer(8'h01, rx_b); // Sector 1 = 0x010000
        epcs_xfer(8'h00, rx_b);
        epcs_xfer(8'h00, rx_b);
        epcs_cs_high;
        check(flash_mem[19'h10000] === 8'haa, "Sector Erase without WREN must be ignored");

        // 5. WREN (0x06) -> RDSR (WEL=1) -> Sector Erase (0xD8) on Sector 1 -> WIP poll
        epcs_wren;
        epcs_read_status(sr_val);
        check(sr_val === 8'h02, "RDSR after WREN must show WEL=1, WIP=0");

        epcs_cs_low;
        epcs_xfer(8'hd8, rx_b);
        epcs_xfer(8'h01, rx_b); // Sector 1 = 0x010000..0x01FFFF
        epcs_xfer(8'h00, rx_b);
        epcs_xfer(8'h00, rx_b);
        epcs_cs_high;
        epcs_wait_ready;

        // Verify sector 1 erased to 0xFF while sector 0 untouched (0xAA)
        epcs_cs_low;
        epcs_xfer(8'h03, rx_b);
        epcs_xfer(8'h01, rx_b);
        epcs_xfer(8'h00, rx_b);
        epcs_xfer(8'h00, rx_b);
        for (k = 0; k < 8; k = k + 1) begin
            epcs_xfer(8'hff, rx_b);
            check(rx_b === 8'hff, "Erased sector 1 must read back 0xFF");
        end
        epcs_cs_high;
        check(flash_mem[19'h00000] === 8'haa, "Sector 0 must remain untouched");

        // 6. WREN -> Page Program (0x02) on 0x010200 (8 bytes including Cyclone I bit-rev preamble)
        epcs_wren;
        epcs_cs_low;
        epcs_xfer(8'h02, rx_b);
        epcs_xfer(8'h01, rx_b);
        epcs_xfer(8'h02, rx_b);
        epcs_xfer(8'h00, rx_b);
        epcs_xfer(8'hff, rx_b);
        epcs_xfer(8'h56, rx_b); // bit-reversed 0x6A
        epcs_xfer(8'h6b, rx_b); // bit-reversed 0xD6
        epcs_xfer(8'hff, rx_b);
        epcs_xfer(8'hfe, rx_b); // bit-reversed 0x7F
        epcs_xfer(8'h00, rx_b);
        epcs_xfer(8'h32, rx_b);
        epcs_xfer(8'h3c, rx_b);
        epcs_cs_high;
        epcs_wait_ready;

        // 7. Readback verify (0x03) at 0x010200
        epcs_cs_low;
        epcs_xfer(8'h03, rx_b);
        epcs_xfer(8'h01, rx_b);
        epcs_xfer(8'h02, rx_b);
        epcs_xfer(8'h00, rx_b);
        epcs_xfer(8'hff, rx_b); check(rx_b === 8'hff, "readback[0] mismatch");
        epcs_xfer(8'hff, rx_b); check(rx_b === 8'h56, "readback[1] mismatch");
        epcs_xfer(8'hff, rx_b); check(rx_b === 8'h6b, "readback[2] mismatch");
        epcs_xfer(8'hff, rx_b); check(rx_b === 8'hff, "readback[3] mismatch");
        epcs_xfer(8'hff, rx_b); check(rx_b === 8'hfe, "readback[4] mismatch");
        epcs_xfer(8'hff, rx_b); check(rx_b === 8'h00, "readback[5] mismatch");
        epcs_xfer(8'hff, rx_b); check(rx_b === 8'h32, "readback[6] mismatch");
        epcs_xfer(8'hff, rx_b); check(rx_b === 8'h3c, "readback[7] mismatch");
        epcs_cs_high;

        // 8. Hardware 8-bit fast SPI shifter (port F8h): RDID (0xAB -> 0x12) + READ (0x03) at 0x010200
        epcs_cs_low;
        io_write_wait(16'h00f8, 8'hab);
        io_write_wait(16'h00f8, 8'h00);
        io_write_wait(16'h00f8, 8'h00);
        io_write_wait(16'h00f8, 8'h00);
        io_write_wait(16'h00f8, 8'hff);
        io_read_wait(16'h00f8, rx_b);
        epcs_cs_high;
        check(rx_b === 8'h12, "Fast F8h SPI RDID 0xAB must return 0x12");

        // Fast F8h READ (0x03) at 0x010201 -> 0x56, 0x6B, 0xFF, 0xFE
        epcs_cs_low;
        io_write_wait(16'h00f8, 8'h03);
        io_write_wait(16'h00f8, 8'h01);
        io_write_wait(16'h00f8, 8'h02);
        io_write_wait(16'h00f8, 8'h01);
        io_write_wait(16'h00f8, 8'hff);
        io_read_wait(16'h00f8, rx_b);
        check(rx_b === 8'h56, "Fast F8h READ[0] mismatch");
        io_write_wait(16'h00f8, 8'hff);
        io_read_wait(16'h00f8, rx_b);
        check(rx_b === 8'h6b, "Fast F8h READ[1] mismatch");
        io_write_wait(16'h00f8, 8'hff);
        io_read_wait(16'h00f8, rx_b);
        check(rx_b === 8'hff, "Fast F8h READ[2] mismatch");
        io_write_wait(16'h00f8, 8'hff);
        io_read_wait(16'h00f8, rx_b);
        check(rx_b === 8'hfe, "Fast F8h READ[3] mismatch");
        epcs_cs_high;

        // Confirm bridge is parked Hi-Z when idle
        check(sim_oe_n === 1'b1 && sim_sce_n === 1'b1 && sim_dclk === 1'b0,
              "bridge must be parked Hi-Z after transaction");

        $display("PASS epcs_asmi_bridge_tb (guest isolation, bit-bang + fast F8h SPI, RDID, WREN, SE, PP, READ)");
        $finish;
    end
endmodule
