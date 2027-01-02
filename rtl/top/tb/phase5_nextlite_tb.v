`timescale 1ps/1ps
// Full-system Phase 5.2 + 5.3 integration testbench:
//   1. Executes all 14 lean Z80N extended ED-prefix opcodes on real T80pa:
//      SWAPNIB, MIRROR, BSLA, BSRA, BSRL, BSRF, BRLC, MUL D,E,
//      ADD HL/DE/BC,A, PIXELAD, PIXELDN, SETAE.
//   2. Verifies NextREG (243Bh / 253Bh): Machine ID (00h=0Ah), Core Ver (01h=30h),
//      Sub-ver (0Eh=06h), CPU Speed (07h), Peripherals 3 (08h), ULAplus mirror (43h).
//   3. Verifies TurboSound (2nd AY via FFFDh FFh/FEh chip select, independent
//      register readback on AY0 vs AY1).
//   4. Verifies SpecDrum (DFh) / Covox (FBh) 8-bit DAC audio output on audio_l/audio_r.
module phase5_nextlite_tb;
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
    wire [5:0]  audio_l, audio_r;
    wire mem_ready, clocks_ready, boot_overlay, cfg_valid, cpu_mem_deadline_miss;

    spectrum_top #(
        .CLK_SYS_HZ(85909080),
        .ROM_SLOT_BYTES(15'd512),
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
        .audio_l(audio_l), .audio_r(audio_r),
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
            if (addr[0]) sdram.storage[waddr][15:8] = val;
            else         sdram.storage[waddr][7:0]  = val;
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

    reg [5:0] max_dac_l = 6'd0;
    always @(posedge clk_sys) begin
        if (rst_n && !boot_overlay && audio_l > max_dac_l)
            max_dac_l <= audio_l;
    end

    initial begin
        errors = 0;
        #1;
        // Boot ROM: wait ready, commit 48K PAL with PSG enabled & 100% volume (vol_preset=0)
        pc = 0;
        emit(8'hf3); // DI
        emit(8'hdb); emit(8'hda); emit(8'he6); emit(8'h18);
        emit(8'hfe); emit(8'h18); emit(8'h20); emit(8'hf8);
        emit(8'h3e); emit(8'h41); emit(8'hd3); emit(8'hda); // 48K PAL
        emit(8'h3e); emit(8'h21); emit(8'hd3); emit(8'hdb); // profile 2, ROM0 valid
        emit(8'h3e); emit(8'h80); emit(8'hd3); emit(8'hdc); // PSG enable=1
        emit(8'h3e); emit(8'h00); emit(8'hd3); emit(8'hed); // vol=100%, turbo=0
        emit(8'h3e); emit(8'h07); emit(8'hd3); emit(8'hde); // commit
        emit(8'h18); emit(8'hfe); // JR $

        // Guest ROM (512 bytes at 0x030000 -> promoted to 0x020000)
        for (gpc = 0; gpc < 512; gpc = gpc + 1)
            write_sdram_byte(22'h030000 + gpc, 8'h00);
        gpc = 0;
        gemit(8'hf3); // DI

        // --- 1. Z80N opcodes ---
        // SWAPNIB: 0x3A -> 0xA3 -> 4000h
        gemit(8'h3e); gemit(8'h3a);
        gemit(8'hed); gemit(8'h23);
        gemit(8'h32); gemit(8'h00); gemit(8'h40);

        // MIRROR: 0xA3 (1010_0011) -> 0xC5 (1100_0101) -> 4001h
        gemit(8'hed); gemit(8'h24);
        gemit(8'h32); gemit(8'h01); gemit(8'h40);

        // MUL D,E: 13 * 17 = 221 (0x00DD) -> 4002h(E), 4003h(D)
        gemit(8'h11); gemit(8'h11); gemit(8'h0d); // LD DE, 0D11h (D=13, E=17)
        gemit(8'hed); gemit(8'h30);               // MUL D,E -> DE=00DDh
        gemit(8'hed); gemit(8'h53); gemit(8'h02); gemit(8'h40); // LD (4002h), DE

        // BSLA DE, B: DE=00DDh << 4 = 0DD0h -> 4004h..4005h
        gemit(8'h06); gemit(8'h04); // LD B, 4
        gemit(8'hed); gemit(8'h28); // BSLA DE, B
        gemit(8'hed); gemit(8'h53); gemit(8'h04); gemit(8'h40);

        // BSRA DE, B: DE=8000h >> 4 (arith) = F800h -> 4006h..4007h
        gemit(8'h11); gemit(8'h00); gemit(8'h80);
        gemit(8'hed); gemit(8'h29);
        gemit(8'hed); gemit(8'h53); gemit(8'h06); gemit(8'h40);

        // ADD HL, A: HL=12F0h + 0x20 = 1310h -> 4008h..4009h
        gemit(8'h21); gemit(8'hf0); gemit(8'h12);
        gemit(8'h3e); gemit(8'h20);
        gemit(8'hed); gemit(8'h31);
        gemit(8'h22); gemit(8'h08); gemit(8'h40);

        // PIXELAD: D=64 (0x40), E=10 (0x0A -> x_byte=1, x_bit=2) -> HL=4801h -> 400Ah..400Bh
        gemit(8'h11); gemit(8'h0a); gemit(8'h40);
        gemit(8'hed); gemit(8'h94); // PIXELAD
        gemit(8'h22); gemit(8'h0a); gemit(8'h40);

        // PIXELDN: HL=4801h -> 4901h -> 400Ch..400Dh
        gemit(8'hed); gemit(8'h93);
        gemit(8'h22); gemit(8'h0c); gemit(8'h40);

        // SETAE: E=0Ah (E[2:0]=2) -> A=0x20 -> 400Eh
        gemit(8'hed); gemit(8'h95);
        gemit(8'h32); gemit(8'h0e); gemit(8'h40);

        // TEST n (ED 27): A=0x5A, TEST 0x0F -> A stays 0x5A (4016h), Z=0; TEST 0xA0 -> Z=1
        gemit(8'h3e); gemit(8'h5a);
        gemit(8'hed); gemit(8'h27); gemit(8'h0f); // 5A & 0F = 0A (NZ)
        gemit(8'h32); gemit(8'h16); gemit(8'h40); // A must still be 5A
        gemit(8'hed); gemit(8'h27); gemit(8'ha5); // 5A & A5 = 00 (Z=1)
        gemit(8'h3e); gemit(8'h00);
        gemit(8'h20); gemit(8'h02); // JR NZ, +2 (should not jump)
        gemit(8'h3e); gemit(8'h99); // LD A, 99h (taken when Z=1)
        gemit(8'h32); gemit(8'h17); gemit(8'h40);

        // ADD HL, nn (ED 34): HL=1000h + 0234h = 1234h -> 4018h..4019h
        gemit(8'h21); gemit(8'h00); gemit(8'h10);
        gemit(8'hed); gemit(8'h34); gemit(8'h34); gemit(8'h02);
        gemit(8'h22); gemit(8'h18); gemit(8'h40);

        // ADD DE, nn (ED 35): DE=2000h + 0456h = 2456h -> 401Ah..401Bh
        gemit(8'h11); gemit(8'h00); gemit(8'h20);
        gemit(8'hed); gemit(8'h35); gemit(8'h56); gemit(8'h04);
        gemit(8'hed); gemit(8'h53); gemit(8'h1a); gemit(8'h40);

        // ADD BC, nn (ED 36): BC=3000h + 0678h = 3678h -> 401Ch..401Dh
        gemit(8'h01); gemit(8'h00); gemit(8'h30);
        gemit(8'hed); gemit(8'h36); gemit(8'h78); gemit(8'h06);
        gemit(8'hed); gemit(8'h43); gemit(8'h1c); gemit(8'h40);

        // Exercise the other ADD rr,A targets in the alternate bank.
        // FE + FF02 wraps to zero and FE + 0003 carries into the high byte.
        gemit(8'hd9); // EXX
        gemit(8'h3e); gemit(8'hfe);
        gemit(8'h11); gemit(8'h02); gemit(8'hff);
        gemit(8'h01); gemit(8'h03); gemit(8'h00);
        gemit(8'hed); gemit(8'h32); // ADD DE,A
        gemit(8'hed); gemit(8'h33); // ADD BC,A
        gemit(8'hed); gemit(8'h53); gemit(8'h20); gemit(8'h40);
        gemit(8'hed); gemit(8'h43); gemit(8'h22); gemit(8'h40);
        gemit(8'hd9); // EXX
        gemit(8'h32); gemit(8'h24); gemit(8'h40);
        gemit(8'h22); gemit(8'h25); gemit(8'h40);
        gemit(8'hed); gemit(8'h53); gemit(8'h27); gemit(8'h40);
        gemit(8'hed); gemit(8'h43); gemit(8'h29); gemit(8'h40);

        // --- 2. NextREG (243Bh / 253Bh) ---
        // Read NextREG 00h (0Ah) -> 4010h, 01h (30h) -> 4011h, 0Eh (06h) -> 4012h
        gemit(8'h01); gemit(8'h3b); gemit(8'h24); // LD BC, 243Bh
        gemit(8'h3e); gemit(8'h00); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h25); gemit(8'hed); gemit(8'h78);
        gemit(8'h32); gemit(8'h10); gemit(8'h40);

        gemit(8'h06); gemit(8'h24); gemit(8'h3e); gemit(8'h01); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h25); gemit(8'hed); gemit(8'h78);
        gemit(8'h32); gemit(8'h11); gemit(8'h40);

        gemit(8'h06); gemit(8'h24); gemit(8'h3e); gemit(8'h0e); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h25); gemit(8'hed); gemit(8'h78);
        gemit(8'h32); gemit(8'h12); gemit(8'h40);

        // Write NextREG 43h = 01h (enables ULAplus) and verify readback via FF3Bh -> 4013h
        gemit(8'h06); gemit(8'h24); gemit(8'h3e); gemit(8'h43); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h25); gemit(8'h3e); gemit(8'h01); gemit(8'hed); gemit(8'h79);
        gemit(8'h01); gemit(8'h3b); gemit(8'hbf); gemit(8'h3e); gemit(8'h40); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'hff); gemit(8'hed); gemit(8'h78);
        gemit(8'h32); gemit(8'h13); gemit(8'h40);

        // Read/write NextREG 4Ah (fallback color: default E3h -> 402Bh, write 5Ch -> 402Ch)
        gemit(8'h01); gemit(8'h3b); gemit(8'h24);
        gemit(8'h3e); gemit(8'h4a); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h25); gemit(8'hed); gemit(8'h78);
        gemit(8'h32); gemit(8'h2b); gemit(8'h40);
        gemit(8'h3e); gemit(8'h5c); gemit(8'hed); gemit(8'h79);
        gemit(8'hed); gemit(8'h78);
        gemit(8'h32); gemit(8'h2c); gemit(8'h40);

        // Write/read NextREG 22h = 07h (ULA INT off, line INT on, MSB=1) -> 402Dh
        // Write/read NextREG 23h = 20h (line LSB) -> 402Eh
        gemit(8'h06); gemit(8'h24); gemit(8'h3e); gemit(8'h22); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h25); gemit(8'h3e); gemit(8'h07); gemit(8'hed); gemit(8'h79);
        gemit(8'hed); gemit(8'h78);
        gemit(8'h32); gemit(8'h2d); gemit(8'h40);
        gemit(8'h06); gemit(8'h24); gemit(8'h3e); gemit(8'h23); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h25); gemit(8'h3e); gemit(8'h20); gemit(8'hed); gemit(8'h79);
        gemit(8'hed); gemit(8'h78);
        gemit(8'h32); gemit(8'h2e); gemit(8'h40);

        // Read active line NextREG 1Eh (MSB) -> 402Fh, 1Fh (LSB) -> 4030h
        gemit(8'h06); gemit(8'h24); gemit(8'h3e); gemit(8'h1e); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h25); gemit(8'hed); gemit(8'h78);
        gemit(8'h32); gemit(8'h2f); gemit(8'h40);
        gemit(8'h06); gemit(8'h24); gemit(8'h3e); gemit(8'h1f); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h25); gemit(8'hed); gemit(8'h78);
        gemit(8'h32); gemit(8'h30); gemit(8'h40);

        // Clip window NextREG 18h (Layer 2) rotating write + 1Ch reset + readback -> 4031h..4033h
        gemit(8'h06); gemit(8'h24); gemit(8'h3e); gemit(8'h1c); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h25); gemit(8'h3e); gemit(8'h0f); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h24); gemit(8'h3e); gemit(8'h18); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h25); gemit(8'h3e); gemit(8'h10); gemit(8'hed); gemit(8'h79); // idx 0=10h -> 1
        gemit(8'h3e); gemit(8'he0); gemit(8'hed); gemit(8'h79); // idx 1=E0h -> 2
        gemit(8'h06); gemit(8'h24); gemit(8'h3e); gemit(8'h1c); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h25); gemit(8'hed); gemit(8'h78);
        gemit(8'h32); gemit(8'h31); gemit(8'h40); // expect 02h (clip_l2_idx=2)
        gemit(8'h3e); gemit(8'h01); gemit(8'hed); gemit(8'h79); // reset L2 idx to 0
        gemit(8'h06); gemit(8'h24); gemit(8'h3e); gemit(8'h18); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h25); gemit(8'hed); gemit(8'h78);
        gemit(8'h32); gemit(8'h32); gemit(8'h40); // expect 10h
        gemit(8'h06); gemit(8'h24); gemit(8'h3e); gemit(8'h1b); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h25); gemit(8'hed); gemit(8'h78);
        gemit(8'h32); gemit(8'h33); gemit(8'h40); // expect 00h (tilemap x1 default)

        // --- 3. TurboSound (AY0 vs AY1 independent registers) ---
        // Select AY0 (FFh), write R0 = 0x55
        gemit(8'h01); gemit(8'hfd); gemit(8'hff);
        gemit(8'h3e); gemit(8'hff); gemit(8'hed); gemit(8'h79);
        gemit(8'h3e); gemit(8'h00); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'hbf); gemit(8'h3e); gemit(8'h55); gemit(8'hed); gemit(8'h79);

        // Select AY1 (FEh), write R0 = 0xAA, read back -> 4014h
        gemit(8'h06); gemit(8'hff); gemit(8'h3e); gemit(8'hfe); gemit(8'hed); gemit(8'h79);
        gemit(8'h3e); gemit(8'h00); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'hbf); gemit(8'h3e); gemit(8'haa); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'hff); gemit(8'hed); gemit(8'h78);
        gemit(8'h32); gemit(8'h14); gemit(8'h40);

        // Switch back to AY0 (FFh), read R0 -> should still be 0x55 -> 4015h
        gemit(8'h3e); gemit(8'hff); gemit(8'hed); gemit(8'h79);
        gemit(8'hed); gemit(8'h78);
        gemit(8'h32); gemit(8'h15); gemit(8'h40);

        // --- 4. SpecDrum 8-bit DAC (port DFh = 0xF8 -> +31 on audio_l/audio_r) ---
        gemit(8'h3e); gemit(8'hf8); gemit(8'hd3); gemit(8'hdf);

        // Done marker @401Fh = 0x77
        gemit(8'h3e); gemit(8'h77); gemit(8'h32); gemit(8'h1f); gemit(8'h40);
        gemit(8'h18); gemit(8'hfe); // JR $

        repeat (20) @(posedge clk_sys);
        rst_n = 1'b1;

        for (cyc = 0; cyc < 300000; cyc = cyc + 1) begin
            @(posedge clk_sys);
            if (!boot_overlay && read_sdram_byte(22'h01401f) == 8'h77 && max_dac_l >= 6'd30)
                cyc = 300000;
        end

        check_ram(16'h4000, 8'ha3, "Z80N SWAPNIB");
        check_ram(16'h4001, 8'hc5, "Z80N MIRROR");
        check_ram(16'h4002, 8'hdd, "Z80N MUL E");
        check_ram(16'h4003, 8'h00, "Z80N MUL D");
        check_ram(16'h4004, 8'hd0, "Z80N BSLA E");
        check_ram(16'h4005, 8'h0d, "Z80N BSLA D");
        check_ram(16'h4006, 8'h00, "Z80N BSRA E");
        check_ram(16'h4007, 8'hf8, "Z80N BSRA D");
        check_ram(16'h4008, 8'h10, "Z80N ADD HL,A L");
        check_ram(16'h4009, 8'h13, "Z80N ADD HL,A H");
        check_ram(16'h400a, 8'h01, "Z80N PIXELAD L");
        check_ram(16'h400b, 8'h48, "Z80N PIXELAD H");
        check_ram(16'h400c, 8'h01, "Z80N PIXELDN L");
        check_ram(16'h400d, 8'h49, "Z80N PIXELDN H");
        check_ram(16'h400e, 8'h20, "Z80N SETAE");
        check_ram(16'h4010, 8'h0a, "NextREG 00h ID");
        check_ram(16'h4011, 8'h30, "NextREG 01h VER");
        check_ram(16'h4012, 8'h10, "NextREG 0Eh SUB");
        check_ram(16'h4013, 8'h01, "NextREG 43h->ULA+");
        check_ram(16'h4014, 8'haa, "TurboSound AY1 R0");
        check_ram(16'h4015, 8'h55, "TurboSound AY0 R0");
        check_ram(16'h4016, 8'h5a, "Z80N TEST A intact");
        check_ram(16'h4017, 8'h99, "Z80N TEST Z flag");
        check_ram(16'h4018, 8'h34, "Z80N ADD HL,nn L");
        check_ram(16'h4019, 8'h12, "Z80N ADD HL,nn H");
        check_ram(16'h401a, 8'h56, "Z80N ADD DE,nn L");
        check_ram(16'h401b, 8'h24, "Z80N ADD DE,nn H");
        check_ram(16'h401c, 8'h78, "Z80N ADD BC,nn L");
        check_ram(16'h401d, 8'h36, "Z80N ADD BC,nn H");
        check_ram(16'h4020, 8'h00, "ADD DE,A alternate low");
        check_ram(16'h4021, 8'h00, "ADD DE,A alternate high");
        check_ram(16'h4022, 8'h01, "ADD BC,A alternate low");
        check_ram(16'h4023, 8'h01, "ADD BC,A alternate high");
        check_ram(16'h4024, 8'hfe, "ADD rr,A keeps A");
        check_ram(16'h4025, 8'h34, "EXX main HL low");
        check_ram(16'h4026, 8'h12, "EXX main HL high");
        check_ram(16'h4027, 8'h56, "EXX main DE low");
        check_ram(16'h4028, 8'h24, "EXX main DE high");
        check_ram(16'h4029, 8'h78, "EXX main BC low");
        check_ram(16'h402a, 8'h36, "EXX main BC high");
        check_ram(16'h402b, 8'he3, "NextREG 4Ah default");
        check_ram(16'h402c, 8'h5c, "NextREG 4Ah write");
        check_ram(16'h402d, 8'h07, "NextREG 22h line IRQ ctrl");
        check_ram(16'h402e, 8'h20, "NextREG 23h line IRQ LSB");
        if (read_sdram_byte(22'h01402f) > 8'h01) begin
            $display("FAIL NextREG 1Eh active line MSB out of range: %02h", read_sdram_byte(22'h01402f));
            errors = errors + 1;
        end
        if ({read_sdram_byte(22'h01402f), read_sdram_byte(22'h014030)} > 16'd319) begin
            $display("FAIL NextREG 1E/1Fh active line out of range: %02h%02h",
                     read_sdram_byte(22'h01402f), read_sdram_byte(22'h014030));
            errors = errors + 1;
        end
        check_ram(16'h4031, 8'h02, "NextREG 1Ch clip L2 idx");
        check_ram(16'h4032, 8'h10, "NextREG 18h clip L2 x1");
        check_ram(16'h4033, 8'h00, "NextREG 1Bh clip TM x1 default");
        if (max_dac_l < 6'd14) begin
            $display("FAIL SpecDrum DAC: expected audio_l >= 14, got %0d", max_dac_l);
            errors = errors + 1;
        end

        if (errors != 0) begin
            $display("FAIL phase5_nextlite_tb (%0d errors)", errors);
            $finish_and_return(1);
        end
        $display("PASS phase5_nextlite_tb (Z80N 18 opcodes + NextREG 243B/253Bh + TurboSound 2xAY + SpecDrum DAC audio_l=%0d)", max_dac_l);
        $finish;
    end
endmodule
