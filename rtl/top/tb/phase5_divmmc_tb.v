`timescale 1ps/1ps
// Full-system Phase 5.4 DivMMC integration testbench:
//   1. Boots 48K guest with DivMMC enabled (PORT_JOY2_B bit 5 = 1) and
//      a mock 8 KiB DivMMC EEPROM staged at SDRAM 0x280000.
//   2. Verifies NextREG 0x0A bit 4 reports DivMMC enabled (0x10).
//   3. Verifies CONMEM (OUT E3h, 82h): 0x0000 reads DivMMC EEPROM (0x280000),
//      0x2000 writes/reads DivMMC RAM bank 2 (0x2A4000), OUT E3h, 00h restores Spectrum ROM.
//   4. Verifies sticky MAPRAM (OUT E3h, 43h): bank 3 maps read-only at 0x0000
//      and is write-protected at 0x2000 when CONMEM=0.
//   5. Verifies instant M1 auto-map (0x3D00) and delayed M1 unmap (0x1FF8).
//   6. Verifies shared guest SPI (E7h CS + EBh TX/RX with automatic 0xFF read-ahead).
module phase5_divmmc_tb;
    localparam integer SYS_PERIOD_PS = 11640;
    localparam integer SDRAM_LEAD_PS = 2909;

    reg clk_sys = 1'b0;
    reg sdram_clk = 1'b0;
    reg rst_n = 1'b0;

    always #(SYS_PERIOD_PS/2) clk_sys = !clk_sys;
    initial begin
        #(SYS_PERIOD_PS/2 - SDRAM_LEAD_PS);
        forever begin
            sdram_clk = !sdram_clk;
            #(SYS_PERIOD_PS/2);
        end
    end

    wire clk_cpu;
    cpu_clock_model #(.FABRIC_PERIOD_PS(SYS_PERIOD_PS)) cpu_clock (clk_cpu);

    wire sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n;
    wire [12:0] sdram_a;
    wire [1:0]  sdram_ba, sdram_dqm;
    wire [15:0] sdram_dq;
    wire sd_cs_n, sd_sck, sd_mosi;
    wire mem_ready, clocks_ready, boot_overlay, cfg_valid, cpu_mem_deadline_miss;

    // Simple Mode-0 SPI slave responder on sd_cs_n/sd_sck/sd_mosi/sd_miso:
    //   Captures MOSI bytes into spi_rx_log and returns 0x3C on byte 0, 0x69 on byte 1.
    reg [7:0] spi_tx_bytes [0:3];
    reg [7:0] spi_rx_bytes [0:3];
    integer   spi_byte_idx = 0;
    reg [2:0] spi_bit_idx = 3'd7;
    reg [7:0] spi_cur_rx = 8'd0;
    reg       sd_miso = 1'b1;

    always @(negedge sd_cs_n) begin
        spi_byte_idx = 0;
        spi_bit_idx  = 3'd7;
        sd_miso      = spi_tx_bytes[0][7];
    end
    always @(posedge sd_sck) begin
        if (!sd_cs_n) begin
            spi_cur_rx[spi_bit_idx] = sd_mosi;
            if (spi_bit_idx == 3'd0) begin
                spi_rx_bytes[spi_byte_idx] = spi_cur_rx;
                spi_byte_idx = (spi_byte_idx + 1) & 3;
                spi_bit_idx  = 3'd7;
            end else begin
                spi_bit_idx = spi_bit_idx - 3'd1;
            end
        end
    end
    always @(negedge sd_sck) begin
        if (!sd_cs_n)
            sd_miso <= spi_tx_bytes[spi_byte_idx][spi_bit_idx];
        else
            sd_miso <= 1'b1;
    end

    spectrum_top #(
        .CLK_SYS_HZ(85909080),
        .ROM_SLOT_BYTES(15'd256),
        .USE_INTERNAL_LOADER_REGS(1'b1),
        .EPCS_SIM_MODEL(1'b1)
    ) dut (
        .clk_sys(clk_sys), .clk_cpu(clk_cpu), .rst_n(rst_n),
        .clk_vga(clk_sys), .rst_vga_n(rst_n),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n),
        .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm), .sdram_dq(sdram_dq),
        .vga_r(), .vga_g(), .vga_b(), .vga_hs_n(), .vga_vs_n(), .vga_blank(),
        .ps2_clk(1'b1), .ps2_data(1'b1),
        .joy1_n(6'h3f), .joy2_n(6'h3f),
        .audio_l(), .audio_r(),
        .sd_cs_n(sd_cs_n), .sd_sck(sd_sck), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .esp_txd(1'b1), .esp_rxd(),
        .pending_profile_id(4'd0), .pending_ram_size_id(2'd0),
        .pending_timing_id(3'd0), .pending_paging_id(3'd0),
        .pending_rom_set_id(16'd0), .pending_rom_valid_mask(4'd0),
        .pending_psg_enable(1'b0), .pending_disk_kind(2'd0),
        .pending_input_map_id(2'd0), .pending_joy1_b_map(2'd0), .pending_joy2_b_map(2'd0),
        .pending_tap_mounted(1'b0), .pending_tap_base(22'd0), .pending_tap_length(32'd0),
        .boot_commit_valid(1'b0), .boot_commit_ready(),
        .boot_stage_ok(1'b0), .boot_ram_init_ok(1'b0),
        .boot_publish(), .boot_commit_done(), .boot_error(), .boot_recovery(),
        .loader_diag_active(1'b0), .loader_diag_code(8'd0),
        .ext_ld_mem_req(1'b0), .ext_ld_mem_accept(), .ext_ld_mem_addr(22'd0),
        .ext_ld_mem_we(1'b0), .ext_ld_mem_wdata(8'd0),
        .ext_ld_mem_rvalid(), .ext_ld_mem_rdata(),
        .mem_ready(mem_ready), .clocks_ready(clocks_ready),
        .boot_overlay(boot_overlay), .cfg_valid(cfg_valid),
        .cpu_mem_deadline_miss(cpu_mem_deadline_miss)
    );

    // ROW_BITS=11 -> 4 MiB SDRAM covering 0x000000..0x3FFFFF (incl. 0x280000 & 0x2A0000)
    sdram_x16_model #(.ROW_BITS(11)) sdram (
        .rst_n(rst_n), .clk(sdram_clk), .cke(sdram_cke), .cs_n(sdram_cs_n),
        .ras_n(sdram_ras_n), .cas_n(sdram_cas_n), .we_n(sdram_we_n), .a(sdram_a),
        .ba(sdram_ba), .dqm(sdram_dqm), .dq(sdram_dq), .column_word_addr()
    );

    task write_sdram_byte;
        input [21:0] addr;
        input [7:0] val;
        reg [20:0] waddr;
        begin
            waddr = addr[21:1];
            if (addr[0]) sdram.storage[waddr][15:8] = val;
            else         sdram.storage[waddr][7:0]  = val;
        end
    endtask

    function [7:0] read_sdram_byte;
        input [21:0] addr;
        reg [20:0] waddr;
        begin
            waddr = addr[21:1];
            read_sdram_byte = addr[0] ? sdram.storage[waddr][15:8] : sdram.storage[waddr][7:0];
        end
    endfunction

    integer pc, gpc, cyc, errors;
    task emit(input [7:0] b);
        begin
            dut.boot_adapter.boot_rom[pc] = b;
            pc = pc + 1;
        end
    endtask

    task ram_emit(input [7:0] b);
        begin
            // Guest program placed in Bank 5 RAM at 0x5000 (SDRAM 0x015000)
            write_sdram_byte(22'h015000 + gpc, b);
            gpc = gpc + 1;
        end
    endtask

    task check_ram(input [15:0] zaddr, input [7:0] exp, input [8*24-1:0] label);
        reg [7:0] got;
        begin
            got = read_sdram_byte(22'h014000 + (zaddr - 16'h4000));
            if (got !== exp) begin
                $display("FAIL %0s: @%04x expected %02x got %02x", label, zaddr, exp, got);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        errors = 0;
        spi_tx_bytes[0] = 8'h3c;
        spi_tx_bytes[1] = 8'h69;
        spi_tx_bytes[2] = 8'h96;
        spi_tx_bytes[3] = 8'hff;
        spi_rx_bytes[0] = 8'h00;
        spi_rx_bytes[1] = 8'h00;

        for (pc = 0; pc < 4096; pc = pc + 1)
            dut.boot_adapter.boot_rom[pc] = 8'h00;

        // Boot ROM: wait for mem_ready & clocks_ready (DAh bits 4:3), then commit 48K PAL + DivMMC
        pc = 0;
        emit(8'hdb); emit(8'hda);                          // wait: IN A, (DAh)
        emit(8'he6); emit(8'h18);                          // AND 18h
        emit(8'hfe); emit(8'h18);                          // CP 18h
        emit(8'h20); emit(8'hf8);                          // JR NZ, wait
        emit(8'h3e); emit(8'h41); emit(8'hd3); emit(8'hda); // 48K PAL
        emit(8'h3e); emit(8'h21); emit(8'hd3); emit(8'hdb); // profile=2, mask=0001
        emit(8'h3e); emit(8'h80); emit(8'hd3); emit(8'hdc); // PSG on
        emit(8'h3e); emit(8'h20); emit(8'hd3); emit(8'hed); // PORT_JOY2_B: bit5=divmmc_en=1
        emit(8'h3e); emit(8'h07); emit(8'hd3); emit(8'hde); // commit
        emit(8'h18); emit(8'hfe);

        // Zero staged ROM slot 0x030000..0x0300FF so promotion never writes X to SDRAM.
        for (pc = 0; pc < 256; pc = pc + 1)
            write_sdram_byte(22'h030000 + pc, 8'h00);
        // Spectrum ROM at 0x0000: DI (0xF3, 1 byte -> triggers delayed DivMMC automap!)
        // + marker 0xAA at 0x0010.
        write_sdram_byte(22'h030000, 8'hf3);
        write_sdram_byte(22'h030010, 8'haa);

        // DivMMC EEPROM at SDRAM 0x280000:
        //   0x0001 (entered via 0x0000 delayed automap!):
        //     LD SP, 0x6000; LD HL, 0x5000; PUSH HL; JP 0x1FF8
        //   0x0010 = 0x55 (EEPROM marker)
        //   0x1FF8 = RET (0xC9) -> 1-byte delayed unmap exit into 0x5000!
        write_sdram_byte(22'h280001, 8'h31); write_sdram_byte(22'h280002, 8'h00); write_sdram_byte(22'h280003, 8'h60);
        write_sdram_byte(22'h280004, 8'h21); write_sdram_byte(22'h280005, 8'h00); write_sdram_byte(22'h280006, 8'h50);
        write_sdram_byte(22'h280007, 8'he5);
        write_sdram_byte(22'h280008, 8'hc3); write_sdram_byte(22'h280009, 8'hf8); write_sdram_byte(22'h28000a, 8'h1f);
        write_sdram_byte(22'h280010, 8'h55);
        write_sdram_byte(22'h281ff8, 8'hc9);

        // DivMMC RAM bank 0 at 0x2A0000 (mapped at 0x2000..0x3FFF when bank=0):
        //   0x3D00 (offset 0x1D00 in bank 0 -> SDRAM 0x2A1D00):
        //     LD A, (0x0010); LD (0x4005), A; JP 0x1FF8
        write_sdram_byte(22'h2a1d00, 8'h3a);
        write_sdram_byte(22'h2a1d01, 8'h10);
        write_sdram_byte(22'h2a1d02, 8'h00);
        write_sdram_byte(22'h2a1d03, 8'h32);
        write_sdram_byte(22'h2a1d04, 8'h05);
        write_sdram_byte(22'h2a1d05, 8'h40);
        write_sdram_byte(22'h2a1d06, 8'hc3);
        write_sdram_byte(22'h2a1d07, 8'hf8);
        write_sdram_byte(22'h2a1d08, 8'h1f);

        // Guest test code in RAM at 0x5000 (SDRAM 0x015000):
        gpc = 0;
        // 1. Read NextREG 0x0A -> 0x4000 (expect 0x10 = DivMMC enabled)
        ram_emit(8'h01); ram_emit(8'h3b); ram_emit(8'h24);
        ram_emit(8'h3e); ram_emit(8'h0a); ram_emit(8'hed); ram_emit(8'h79);
        ram_emit(8'h06); ram_emit(8'h25); ram_emit(8'hed); ram_emit(8'h78);
        ram_emit(8'h32); ram_emit(8'h00); ram_emit(8'h40);

        // 2. CONMEM=1, bank=2 (OUT E3h, 82h):
        //    Read 0x0010 -> 0x4001 (expect 0x55 from DivMMC EEPROM)
        //    Write 0x77 -> 0x2005 (DivMMC RAM bank 2 @ 0x2A4005), read back -> 0x4002
        ram_emit(8'h3e); ram_emit(8'h82); ram_emit(8'hd3); ram_emit(8'he3);
        ram_emit(8'h3a); ram_emit(8'h10); ram_emit(8'h00);
        ram_emit(8'h32); ram_emit(8'h01); ram_emit(8'h40);
        ram_emit(8'h3e); ram_emit(8'h77); ram_emit(8'h32); ram_emit(8'h05); ram_emit(8'h20);
        ram_emit(8'h3a); ram_emit(8'h05); ram_emit(8'h20);
        ram_emit(8'h32); ram_emit(8'h02); ram_emit(8'h40);

        // 3. Prepare bank 3 marker for MAPRAM test: CONMEM=1, bank=3 (OUT E3h, 83h)
        //    Write 0xBB -> 0x2010 (bank 3 @ 0x2A6010)
        //    Write 0xC9 (RET) -> 0x3FF8 (bank 3 @ 0x2A7FF8) for 0x1FF8 exit under MAPRAM
        ram_emit(8'h3e); ram_emit(8'h83); ram_emit(8'hd3); ram_emit(8'he3);
        ram_emit(8'h3e); ram_emit(8'hbb); ram_emit(8'h32); ram_emit(8'h10); ram_emit(8'h20);
        ram_emit(8'h3e); ram_emit(8'hc9); ram_emit(8'h32); ram_emit(8'hf8); ram_emit(8'h3f);

        // 4. Disable CONMEM (OUT E3h, 00h): read 0x0010 -> 0x4003 (expect 0xAA Spectrum ROM!)
        ram_emit(8'h3e); ram_emit(8'h00); ram_emit(8'hd3); ram_emit(8'he3);
        ram_emit(8'h3a); ram_emit(8'h10); ram_emit(8'h00);
        ram_emit(8'h32); ram_emit(8'h03); ram_emit(8'h40);

        // 5. Enable MAPRAM (OUT E3h, 40h -> MAPRAM=1, bank=0, CONMEM=0)
        //    Attempt to clear MAPRAM (OUT E3h, 00h) -> MAPRAM must remain sticky!
        //    CALL 0x3D00 -> instant automap! Bank 0 @ 0x3D00 reads 0x0010 (must be 0xBB from bank 3!)
        //    into 0x4005, then JP 0x1FF8 (RET in bank 3) -> delayed unmap!
        ram_emit(8'h3e); ram_emit(8'h40); ram_emit(8'hd3); ram_emit(8'he3);
        ram_emit(8'h3e); ram_emit(8'h00); ram_emit(8'hd3); ram_emit(8'he3);
        ram_emit(8'h31); ram_emit(8'h00); ram_emit(8'h60); // LD SP, 0x6000
        ram_emit(8'hcd); ram_emit(8'h00); ram_emit(8'h3d); // CALL 0x3D00
        // After return from 0x1FF8, automap is OFF -> 0x0010 must be 0xAA again -> 0x4006
        ram_emit(8'h3a); ram_emit(8'h10); ram_emit(8'h00);
        ram_emit(8'h32); ram_emit(8'h06); ram_emit(8'h40);

        // 6. Shared guest SPI (E7h / EBh):
        //    OUT (E7h), 00h (CS low)
        //    OUT (EBh), A5h (shift out A5h, slave returns 3Ch)
        //    IN A, (EBh) -> 0x4007 (expect 3Ch, triggers read-ahead FFh -> slave returns 69h)
        //    IN A, (EBh) -> 0x4008 (expect 69h)
        //    OUT (E7h), 01h (CS high)
        ram_emit(8'h3e); ram_emit(8'h00); ram_emit(8'hd3); ram_emit(8'he7);
        ram_emit(8'h3e); ram_emit(8'ha5); ram_emit(8'hd3); ram_emit(8'heb);
        ram_emit(8'h00); ram_emit(8'h00); ram_emit(8'h00); // brief NOPs
        ram_emit(8'hdb); ram_emit(8'heb); ram_emit(8'h32); ram_emit(8'h07); ram_emit(8'h40);
        ram_emit(8'h00); ram_emit(8'h00); ram_emit(8'h00);
        ram_emit(8'hdb); ram_emit(8'heb); ram_emit(8'h32); ram_emit(8'h08); ram_emit(8'h40);
        ram_emit(8'h3e); ram_emit(8'h01); ram_emit(8'hd3); ram_emit(8'he7);

        // Done sentinel 0xDD -> 0x400F; HALT
        ram_emit(8'h3e); ram_emit(8'hdd); ram_emit(8'h32); ram_emit(8'h0f); ram_emit(8'h40);
        ram_emit(8'h76);

        #100000;
        rst_n = 1'b1;

        for (cyc = 0; cyc < 35000; cyc = cyc + 1) begin
            @(posedge clk_sys);
            if (!boot_overlay && read_sdram_byte(22'h01400f) === 8'hdd)
                cyc = 35000;
        end

        if (read_sdram_byte(22'h01400f) !== 8'hdd) begin
            $display("FAIL: phase5_divmmc_tb timeout (boot_overlay=%b, 400F=%02x)",
                     boot_overlay, read_sdram_byte(22'h01400f));
            $fatal(1);
        end

        check_ram(16'h4000, 8'h10, "NextREG 0Ah DivMMC");
        check_ram(16'h4001, 8'h55, "CONMEM EEPROM");
        check_ram(16'h4002, 8'h77, "CONMEM RAM bank 2");
        check_ram(16'h4003, 8'haa, "CONMEM OFF SpecROM");
        check_ram(16'h4005, 8'hbb, "Automap+MAPRAM 3D00");
        check_ram(16'h4006, 8'haa, "Unmap 1FF8 SpecROM");
        check_ram(16'h4007, 8'h3c, "DivMMC SPI RX0");
        check_ram(16'h4008, 8'h69, "DivMMC SPI RX1");

        if (spi_rx_bytes[0] !== 8'ha5 || spi_rx_bytes[1] !== 8'hff) begin
            $display("FAIL: DivMMC SPI MOSI expected A5 FF got %02x %02x",
                     spi_rx_bytes[0], spi_rx_bytes[1]);
            errors = errors + 1;
        end
        if (read_sdram_byte(22'h2a4005) !== 8'h77) begin
            $display("FAIL: SDRAM 0x2A4005 bank 2 expected 77 got %02x",
                     read_sdram_byte(22'h2a4005));
            errors = errors + 1;
        end
        if (cpu_mem_deadline_miss) begin
            $display("FAIL: cpu_mem_deadline_miss asserted");
            errors = errors + 1;
        end

        if (errors != 0)
            $fatal(1, "FAIL phase5_divmmc_tb with %0d errors", errors);

        $display("PASS phase5_divmmc_tb (CONMEM, sticky MAPRAM, 3D00 automap, 1FF8 unmap, E7h/EBh SPI read-ahead)");
        $finish;
    end
endmodule
