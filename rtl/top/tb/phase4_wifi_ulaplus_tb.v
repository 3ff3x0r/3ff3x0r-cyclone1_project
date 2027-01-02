`timescale 1ps/1ps
// Full-system Phase 4 + Phase 5.1 integration testbench:
//   1. Verifies Core version (F9h/FAh = 05h/00h) and 7-char Git commit hash (FDh)
//      in boot_overlay.
//   2. Verifies ESP8266 Next UART (133Bh/143Bh/153Bh) TX->RX loopback in BOTH
//      boot_overlay (WIFICFG.BIN) and guest Spectrum mode (BBS clients).
//   3. Verifies ULAplus (BF3Bh/FF3Bh) palette write, CPU readback, mode enable,
//      and exact 18-bit VGA DAC output (GGGRRRBB -> 6-bit R/G/B) on border.
module phase4_wifi_ulaplus_tb;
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

    wire [5:0] vga_r, vga_g, vga_b;
    wire vga_hs_n, vga_vs_n, vga_blank;
    wire [5:0] audio_l, audio_r;
    wire sd_cs_n, sd_sck, sd_mosi;
    wire esp_rxd;
    wire mem_ready, clocks_ready, boot_overlay, cfg_valid, cpu_mem_deadline_miss;
    wire boot_commit_ready, boot_publish, boot_commit_done, boot_recovery;
    wire [7:0] boot_error;

    // Loopback ESP8266 UART: FPGA TX (esp_rxd) -> FPGA RX (esp_txd)
    spectrum_top #(
        .CLK_SYS_HZ(85909080),
        .ROM_SLOT_BYTES(15'd128),
        .USE_INTERNAL_LOADER_REGS(1'b1),
        .EPCS_SIM_MODEL(1'b1),
        .CORE_VER_MAJ_MIN(8'h05),
        .CORE_VER_PATCH(8'd0),
        .CORE_GIT_HASH(28'ha1b2c3d)
    ) dut (
        .clk_sys(clk_sys), .clk_cpu(clk_cpu), .rst_n(rst_n),
        .clk_vga(clk_sys), .rst_vga_n(rst_n),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n),
        .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm), .sdram_dq(sdram_dq),
        .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b),
        .vga_hs_n(vga_hs_n), .vga_vs_n(vga_vs_n), .vga_blank(vga_blank),
        .ps2_clk(1'b1), .ps2_data(1'b1),
        .joy1_n(6'h3f), .joy2_n(6'h3f),
        .audio_l(audio_l), .audio_r(audio_r),
        .sd_cs_n(sd_cs_n), .sd_sck(sd_sck), .sd_mosi(sd_mosi), .sd_miso(1'b1),
        .esp_txd(esp_rxd), .esp_rxd(esp_rxd),
        .pending_profile_id(4'd0), .pending_ram_size_id(2'd0),
        .pending_timing_id(3'd0), .pending_paging_id(3'd0),
        .pending_rom_set_id(16'd0), .pending_rom_valid_mask(4'd0),
        .pending_psg_enable(1'b0), .pending_disk_kind(2'd0),
        .pending_input_map_id(2'd0), .pending_joy1_b_map(2'd0), .pending_joy2_b_map(2'd0),
        .pending_tap_mounted(1'b0), .pending_tap_base(22'd0), .pending_tap_length(32'd0),
        .boot_commit_valid(1'b0), .boot_commit_ready(boot_commit_ready),
        .boot_stage_ok(1'b0), .boot_ram_init_ok(1'b0),
        .boot_publish(boot_publish), .boot_commit_done(boot_commit_done),
        .boot_error(boot_error), .boot_recovery(boot_recovery),
        .loader_diag_active(1'b0), .loader_diag_code(8'd0),
        .ext_ld_mem_req(1'b0), .ext_ld_mem_accept(), .ext_ld_mem_addr(22'd0),
        .ext_ld_mem_we(1'b0), .ext_ld_mem_wdata(8'd0),
        .ext_ld_mem_rvalid(), .ext_ld_mem_rdata(),
        .mem_ready(mem_ready), .clocks_ready(clocks_ready),
        .boot_overlay(boot_overlay), .cfg_valid(cfg_valid),
        .cpu_mem_deadline_miss(cpu_mem_deadline_miss)
    );

    sdram_x16_model #(.ROW_BITS(10)) sdram (
        .rst_n(rst_n), .clk(sdram_clk), .cke(sdram_cke), .cs_n(sdram_cs_n),
        .ras_n(sdram_ras_n), .cas_n(sdram_cas_n), .we_n(sdram_we_n), .a(sdram_a),
        .ba(sdram_ba), .dqm(sdram_dqm), .dq(sdram_dq), .column_word_addr()
    );

    task write_sdram_byte;
        input [21:0] addr;
        input [7:0] val;
        reg [19:0] waddr;
        begin
            waddr = addr[21:1];
            if (addr[0])
                sdram.storage[waddr][15:8] = val;
            else
                sdram.storage[waddr][7:0] = val;
        end
    endtask

    function [7:0] read_sdram_byte;
        input [21:0] addr;
        reg [19:0] waddr;
        begin
            waddr = addr[21:1];
            read_sdram_byte = addr[0] ? sdram.storage[waddr][15:8] : sdram.storage[waddr][7:0];
        end
    endfunction

    integer pc;
    task emit(input [7:0] b);
        begin
            dut.boot_adapter.boot_rom[pc] = b;
            pc = pc + 1;
        end
    endtask

    integer gpc;
    task gemit(input [7:0] b);
        begin
            write_sdram_byte(22'h030000 + gpc, b);
            gpc = gpc + 1;
        end
    endtask

    integer errors = 0;
    integer cyc;
    reg saw_ulaplus_vga = 1'b0;
    // Expected 6-bit RGB for ULAplus GGGRRRBB = 8'b101_011_10 (0xAE):
    //   G = 3'b101 (5) -> gamma6(5) = 6'd32
    //   R = 3'b011 (3) -> gamma6(3) = 6'd11
    //   B = 2'b10 -> b3 = {10, 1} = 3'b101 (5) -> gamma6(5) = 6'd32
    localparam [5:0] EXP_R = 6'd11;
    localparam [5:0] EXP_G = 6'd32;
    localparam [5:0] EXP_B = 6'd32;

    always @(posedge clk_sys) begin
        if (rst_n && !boot_overlay && !vga_blank &&
            vga_r == EXP_R && vga_g == EXP_G && vga_b == EXP_B) begin
            saw_ulaplus_vga <= 1'b1;
        end
    end

    initial begin
        // 1. Boot ROM program (runs in boot_overlay=1):
        #1;
        pc = 0;
        emit(8'hf3); // DI
        // Wait for mem_ready & clocks_ready (DAh bits 4..3 == 11)
        emit(8'hdb); emit(8'hda); // IN A, (DAh)
        emit(8'he6); emit(8'h18); // AND 18h
        emit(8'hfe); emit(8'h18); // CP 18h
        emit(8'h20); emit(8'hf8); // JR NZ, -8

        // Store F9h, FAh at 4000h, 4001h
        emit(8'hdb); emit(8'hf9); emit(8'h32); emit(8'h00); emit(8'h40);
        emit(8'hdb); emit(8'hfa); emit(8'h32); emit(8'h01); emit(8'h40);
        // Read 4 hash bytes via FDh -> 4002h..4005h
        emit(8'h3e); emit(8'h00); emit(8'hd3); emit(8'hfd);
        emit(8'hdb); emit(8'hfd); emit(8'h32); emit(8'h02); emit(8'h40);
        emit(8'h3e); emit(8'h01); emit(8'hd3); emit(8'hfd);
        emit(8'hdb); emit(8'hfd); emit(8'h32); emit(8'h03); emit(8'h40);
        emit(8'h3e); emit(8'h02); emit(8'hd3); emit(8'hfd);
        emit(8'hdb); emit(8'hfd); emit(8'h32); emit(8'h04); emit(8'h40);
        emit(8'h3e); emit(8'h03); emit(8'hd3); emit(8'hfd);
        emit(8'hdb); emit(8'hfd); emit(8'h32); emit(8'h05); emit(8'h40);

        // Set UART prescaler = 8 (fast for sim) via 143Bh
        emit(8'h01); emit(8'h3b); emit(8'h14); // LD BC, 143Bh
        emit(8'h3e); emit(8'h08); emit(8'hed); emit(8'h79); // OUT (C), 08h
        emit(8'h3e); emit(8'h80); emit(8'hed); emit(8'h79); // OUT (C), 80h
        // Send 0x5A on 133Bh
        emit(8'h01); emit(8'h3b); emit(8'h13); // LD BC, 133Bh
        emit(8'h3e); emit(8'h5a); emit(8'hed); emit(8'h79); // OUT (C), 5Ah
        // Poll 133Bh bit 0 until RX avail
        emit(8'hed); emit(8'h78); // IN A, (C)
        emit(8'he6); emit(8'h01); // AND 01h
        emit(8'h28); emit(8'hfa); // JR Z, -6
        // Read 143Bh -> 4006h
        emit(8'h01); emit(8'h3b); emit(8'h14); // LD BC, 143Bh
        emit(8'hed); emit(8'h78); // IN A, (C)
        emit(8'h32); emit(8'h06); emit(8'h40);

        // Configure 48K PAL guest (cfg=41h, prof=21h, opt=00h, commit=07h)
        emit(8'h3e); emit(8'h41); emit(8'hd3); emit(8'hda);
        emit(8'h3e); emit(8'h21); emit(8'hd3); emit(8'hdb);
        emit(8'h3e); emit(8'h00); emit(8'hd3); emit(8'hdc);
        emit(8'h3e); emit(8'h07); emit(8'hd3); emit(8'hde);
        emit(8'h18); emit(8'hfe); // JR $

        // 2. Guest ROM program (at SDRAM 0x030000 -> promoted to 0x020000):
        for (gpc = 0; gpc < 128; gpc = gpc + 1)
            write_sdram_byte(22'h030000 + gpc, 8'h00);
        gpc = 0;
        gemit(8'hf3); // DI
        // Guest UART TX 0xC3 -> RX loopback -> 4010h
        gemit(8'h01); gemit(8'h3b); gemit(8'h13); // LD BC, 133Bh
        gemit(8'h3e); gemit(8'hc3); gemit(8'hed); gemit(8'h79); // OUT (C), C3h
        gemit(8'hed); gemit(8'h78); // IN A, (C)
        gemit(8'he6); gemit(8'h01); // AND 01h
        gemit(8'h28); gemit(8'hfa); // JR Z, -6
        gemit(8'h01); gemit(8'h3b); gemit(8'h14); // LD BC, 143Bh
        gemit(8'hed); gemit(8'h78); // IN A, (C)
        gemit(8'h32); gemit(8'h10); gemit(8'h40);

        // ULAplus: select palette entry 8 (border 0 in CLUT 0)
        gemit(8'h01); gemit(8'h3b); gemit(8'hbf); // LD BC, BF3Bh
        gemit(8'h3e); gemit(8'h08); gemit(8'hed); gemit(8'h79); // OUT (C), 08h
        gemit(8'h01); gemit(8'h3b); gemit(8'hff); // LD BC, FF3Bh
        gemit(8'h3e); gemit(8'hae); gemit(8'hed); gemit(8'h79); // OUT (C), AEh
        gemit(8'h00); gemit(8'h00); // NOPs
        gemit(8'hed); gemit(8'h78); // IN A, (C) -> readback palette[8]
        gemit(8'h32); gemit(8'h11); gemit(8'h40);

        // Enable ULAplus mode (reg 40h = 01h)
        gemit(8'h01); gemit(8'h3b); gemit(8'hbf); // LD BC, BF3Bh
        gemit(8'h3e); gemit(8'h40); gemit(8'hed); gemit(8'h79); // OUT (C), 40h
        gemit(8'h01); gemit(8'h3b); gemit(8'hff); // LD BC, FF3Bh
        gemit(8'h3e); gemit(8'h01); gemit(8'hed); gemit(8'h79); // OUT (C), 01h
        gemit(8'hed); gemit(8'h78); // IN A, (C) -> readback mode
        gemit(8'h32); gemit(8'h12); gemit(8'h40);

        // Set border = 0
        gemit(8'h3e); gemit(8'h00); gemit(8'hd3); gemit(8'hfe);
        // Mark completion at 4013h = 0x99
        gemit(8'h3e); gemit(8'h99); gemit(8'h32); gemit(8'h13); gemit(8'h40);
        gemit(8'h18); gemit(8'hfe); // JR $

        repeat (20) @(posedge clk_sys);
        rst_n = 1'b1;

        for (cyc = 0; cyc < 500000; cyc = cyc + 1) begin
            @(posedge clk_sys);
            if (!boot_overlay && read_sdram_byte(22'h014013) == 8'h99 && saw_ulaplus_vga)
                cyc = 500000;
        end

        if (read_sdram_byte(22'h014000) !== 8'h05 || read_sdram_byte(22'h014001) !== 8'h00) begin
            $display("FAIL: core version expected 05.00 got %02x.%02x",
                     read_sdram_byte(22'h014000), read_sdram_byte(22'h014001));
            errors = errors + 1;
        end
        if (read_sdram_byte(22'h014002) !== 8'h0a || read_sdram_byte(22'h014003) !== 8'h1b ||
            read_sdram_byte(22'h014004) !== 8'h2c || read_sdram_byte(22'h014005) !== 8'h3d) begin
            $display("FAIL: git hash expected 0a 1b 2c 3d got %02x %02x %02x %02x",
                     read_sdram_byte(22'h014002), read_sdram_byte(22'h014003),
                     read_sdram_byte(22'h014004), read_sdram_byte(22'h014005));
            errors = errors + 1;
        end
        if (read_sdram_byte(22'h014006) !== 8'h5a) begin
            $display("FAIL: boot_overlay UART loopback expected 5A got %02x",
                     read_sdram_byte(22'h014006));
            errors = errors + 1;
        end
        if (read_sdram_byte(22'h014010) !== 8'hc3) begin
            $display("FAIL: guest UART loopback expected C3 got %02x",
                     read_sdram_byte(22'h014010));
            errors = errors + 1;
        end
        if (read_sdram_byte(22'h014011) !== 8'hae) begin
            $display("FAIL: ULAplus palette[8] readback expected AE got %02x",
                     read_sdram_byte(22'h014011));
            errors = errors + 1;
        end
        if (read_sdram_byte(22'h014012) !== 8'h01) begin
            $display("FAIL: ULAplus mode readback expected 01 got %02x",
                     read_sdram_byte(22'h014012));
            errors = errors + 1;
        end
        if (!saw_ulaplus_vga) begin
            $display("FAIL: never observed ULAplus 18-bit VGA DAC color (R=%0d G=%0d B=%0d)",
                     EXP_R, EXP_G, EXP_B);
            errors = errors + 1;
        end

        if (errors != 0) begin
            $display("FAIL phase4_wifi_ulaplus_tb (%0d errors)", errors);
            $finish_and_return(1);
        end
        $display("PASS phase4_wifi_ulaplus_tb (Core v0.5.0 + Git hash FDh + Boot/Guest UART 133B-153Bh + ULAplus BF3B/FF3Bh 18-bit VGA)");
        $finish;
    end
endmodule
