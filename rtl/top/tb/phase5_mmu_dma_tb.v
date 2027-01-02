`timescale 1ps/1ps
// Full-system Phase 5.7 integration testbench:
//   1. Z80N NEXTREG r, n (ED 91) and NEXTREG r, A (ED 92) opcodes on real T80pa.
//   2. NextREG 0x50..0x57 8 KiB MMU: maps Layer 2 page 16 (0x2C0000) to slot 6
//      (0xC000) and extended Next RAM page 30 (0x2E4000) to slot 7 (0xE000).
//   3. Z80-DMA (port 6Bh): WR0/WR1/WR2/WR4/WR6 memory-to-memory block copy
//      across MMU slots (0xE000 -> 0xC000) and fixed-source fill (0x55 x 8).
module phase5_mmu_dma_tb;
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
    wire mem_ready, clocks_ready, boot_overlay, cfg_valid, cpu_mem_deadline_miss;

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
        .sd_cs_n(), .sd_sck(), .sd_mosi(), .sd_miso(1'b1),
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

    task gemit(input [7:0] b);
        begin
            write_sdram_byte(22'h030000 + gpc, b);
            gpc = gpc + 1;
        end
    endtask

    task dma_out(input [7:0] b);
        begin
            gemit(8'h3e); gemit(b);      // LD A, b
            gemit(8'hd3); gemit(8'h6b);  // OUT (6Bh), A
        end
    endtask

    task check_sdram(input [21:0] paddr, input [7:0] exp, input [8*24-1:0] label);
        reg [7:0] got;
        begin
            got = read_sdram_byte(paddr);
            if (got !== exp) begin
                $display("FAIL %0s: @%06x expected %02x got %02x", label, paddr, exp, got);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        errors = 0;
        #1;
        // Boot ROM: commit 48K PAL
        pc = 0;
        emit(8'hf3);
        emit(8'hdb); emit(8'hda); emit(8'he6); emit(8'h18);
        emit(8'hfe); emit(8'h18); emit(8'h20); emit(8'hf8);
        emit(8'h3e); emit(8'h41); emit(8'hd3); emit(8'hda);
        emit(8'h3e); emit(8'h21); emit(8'hd3); emit(8'hdb);
        emit(8'h3e); emit(8'h00); emit(8'hd3); emit(8'hdc);
        emit(8'h3e); emit(8'h07); emit(8'hd3); emit(8'hde);
        emit(8'h18); emit(8'hfe);

        // Guest ROM at 0x0000:
        gpc = 0;
        gemit(8'hf3); // DI
        // 1. Z80N NEXTREG 0x56, 16 (ED 91 56 10) -> map Layer 2 page 16 (0x2C0000) to 0xC000
        gemit(8'hed); gemit(8'h91); gemit(8'h56); gemit(8'h10);
        // 2. Z80N NEXTREG 0x57, A (ED 92 57) with A=30 -> map ext RAM page 30 (0x2E4000) to 0xE000
        gemit(8'h3e); gemit(8'h1e);
        gemit(8'hed); gemit(8'h92); gemit(8'h57);
        // 3. Write 4 signature bytes A1 B2 C3 D4 to 0xE000..0xE003 and 0x55 fill byte at 0xE010
        gemit(8'h21); gemit(8'h00); gemit(8'he0); // LD HL, E000h
        gemit(8'h36); gemit(8'ha1); gemit(8'h23);
        gemit(8'h36); gemit(8'hb2); gemit(8'h23);
        gemit(8'h36); gemit(8'hc3); gemit(8'h23);
        gemit(8'h36); gemit(8'hd4);
        gemit(8'h3e); gemit(8'h55); gemit(8'h32); gemit(8'h10); gemit(8'he0);
        // 4. Z80-DMA (port 6Bh): copy 4 bytes from 0xE000 (page 30) -> 0xC000 (Layer 2 page 16)
        dma_out(8'hc3); // WR6 Reset
        dma_out(8'h7d); // WR0: A->B, A_lo, A_hi, Len_lo, Len_hi
        dma_out(8'h00); dma_out(8'he0); // Port A = 0xE000
        dma_out(8'h04); dma_out(8'h00); // Length = 4
        dma_out(8'h14); // WR1: Port A mem, inc
        dma_out(8'h10); // WR2: Port B mem, inc
        dma_out(8'had); // WR4: continuous, Port B_lo, Port B_hi
        dma_out(8'h00); dma_out(8'hc0); // Port B = 0xC000
        dma_out(8'hcf); // WR6 Load
        dma_out(8'h87); // WR6 Enable DMA!
        // 5. Z80-DMA fill: fixed source 0xE010 (0x55) -> 8 bytes at 0xC010..0xC017
        dma_out(8'hc3);
        dma_out(8'h7d);
        dma_out(8'h10); dma_out(8'he0); // Port A = 0xE010
        dma_out(8'h08); dma_out(8'h00); // Length = 8
        dma_out(8'h24); // WR1: Port A mem, FIXED (bits 5:4 = 10)
        dma_out(8'h10); // WR2: Port B mem, inc
        dma_out(8'had);
        dma_out(8'h10); dma_out(8'hc0); // Port B = 0xC010
        dma_out(8'hcf);
        dma_out(8'h87);
        // 5b. Map pages 95 (0x5F), 96 (0x60), and 127 (0x7F) into slot 5 (0xA000)
        //     and write distinct signatures to confirm zero aliasing above page 95.
        gemit(8'hed); gemit(8'h91); gemit(8'h55); gemit(8'h5f); // page 95 -> 0x366000
        gemit(8'h3e); gemit(8'h5f); gemit(8'h32); gemit(8'h00); gemit(8'ha0);
        gemit(8'hed); gemit(8'h91); gemit(8'h55); gemit(8'h60); // page 96 -> 0x368000
        gemit(8'h3e); gemit(8'h60); gemit(8'h32); gemit(8'h00); gemit(8'ha0);
        gemit(8'hed); gemit(8'h91); gemit(8'h55); gemit(8'h7f); // page 127 -> 0x3A6000
        gemit(8'h3e); gemit(8'h7f); gemit(8'h32); gemit(8'h00); gemit(8'ha0);
        // 6. Done marker 0x99 at 0x4000 (SDRAM 0x014000)
        gemit(8'h3e); gemit(8'h99);
        gemit(8'h32); gemit(8'h00); gemit(8'h40);
        gemit(8'h18); gemit(8'hfe);

        while (gpc < 256) gemit(8'h00);

        rst_n = 1'b0;
        repeat (10) @(posedge clk_sys);
        rst_n = 1'b1;

        for (cyc = 0; cyc < 180000; cyc = cyc + 1) begin
            @(posedge clk_sys);
            if (!boot_overlay && read_sdram_byte(22'h014000) == 8'h99)
                cyc = 180000;
        end

        check_sdram(22'h014000, 8'h99, "Guest done marker");
        check_sdram(22'h2e4000, 8'ha1, "MMU page30 [0]");
        check_sdram(22'h2e4003, 8'hd4, "MMU page30 [3]");
        check_sdram(22'h2c0000, 8'ha1, "DMA copy -> L2 [0]");
        check_sdram(22'h2c0001, 8'hb2, "DMA copy -> L2 [1]");
        check_sdram(22'h2c0002, 8'hc3, "DMA copy -> L2 [2]");
        check_sdram(22'h2c0003, 8'hd4, "DMA copy -> L2 [3]");
        check_sdram(22'h2c0010, 8'h55, "DMA fill -> L2 [0]");
        check_sdram(22'h2c0017, 8'h55, "DMA fill -> L2 [7]");
        check_sdram(22'h366000, 8'h5f, "MMU page95 (0x5F) -> 0x366000");
        check_sdram(22'h368000, 8'h60, "MMU page96 (0x60) -> 0x368000");
        check_sdram(22'h3a6000, 8'h7f, "MMU page127 (0x7F) -> 0x3A6000");

        if (errors != 0) begin
            $display("FAIL phase5_mmu_dma_tb (%0d errors)", errors);
            $finish(1);
        end
        $display("PASS phase5_mmu_dma_tb (NEXTREG ED 91/92, MMU 0x50-0x57 incl. p95/p96/p127, Z80-DMA copy + fill)");
        $finish;
    end
endmodule
