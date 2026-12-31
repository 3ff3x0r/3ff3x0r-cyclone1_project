`timescale 1ps/1ps

// Full-system Phase 3 Step C NMI freeze & readback test on spectrum_top
// with real PS/2 serial F8 frame, real T80pa, real SDRAM, and boot_loader_regs:
//  1. Boots Sinclair 128K guest (PSG enabled) from tiny boot ROM.
//  2. Guest sets SP=9000h, writes RAM canaries, sets border=3/beeper=1/mic=0,
//     sets 7FFDh=15h, programs AY R0=34h/R7=38h and selects AY reg 5, sets IM 2,
//     I=3Bh, loads known main+alt registers + IX/IY, enables interrupts (EI),
//     signals ready at 8104h=5Ah, and loops at a known PC.
//  3. Testbench sends a real PS/2 Set-2 F8 make frame (0x0A) over ps2_clk/ps2_data.
//  4. Verifies T80pa accepts NMI, enters nmi_overlay at 0x0066 (SDRAM 0x04A166),
//     executes the NMI saver stub, saves exact Z80 + AY registers into SDRAM
//     0x04A1C0..0x04A1F0, triggers nmi_done on 0x00FE, and returns cleanly to
//     boot_overlay with boot_nmi_frozen=1.
//  5. Boot ROM reads ports F4h..F7h and writes them to 0x6000..0x6003 (SDRAM
//     0x040000..0x040003). Verifies exact F4h/F5h/F6h/F7h values, exact saved
//     registers, exact saved AY regs, and zero guest RAM corruption.
module phase3_nmi_tb;
    localparam integer SYS_PERIOD_PS = 11640;
    localparam integer SDRAM_LEAD_PS = 2909;

    reg clk_sys = 1'b0;
    reg sdram_clk = 1'b0;
    reg rst_n = 1'b0;
    reg ps2_clk = 1'b1;
    reg ps2_data = 1'b1;

    always #(SYS_PERIOD_PS/2) clk_sys = !clk_sys;
    initial begin
        #(SYS_PERIOD_PS/2 - SDRAM_LEAD_PS);
        forever begin
            sdram_clk = !sdram_clk;
            #(SYS_PERIOD_PS/2);
        end
    end

    wire sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n;
    wire [12:0] sdram_a;
    wire [1:0]  sdram_ba, sdram_dqm;
    wire [15:0] sdram_dq;
    wire mem_ready, clocks_ready, boot_overlay, cfg_valid, cpu_mem_deadline_miss;

    wire clk_cpu;
    cpu_clock_model #(.FABRIC_PERIOD_PS(SYS_PERIOD_PS)) cpu_clock (clk_cpu);

    spectrum_top #(
        .ROM_SLOT_BYTES(15'd64),
        .USE_INTERNAL_LOADER_REGS(1'b1),
        .EPCS_SIM_MODEL(1'b1)
    ) dut (
        .clk_sys(clk_sys), .clk_cpu(clk_cpu), .rst_n(rst_n), .clk_vga(clk_sys), .rst_vga_n(rst_n),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n),
        .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n), .sdram_a(sdram_a),
        .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm), .sdram_dq(sdram_dq),
        .vga_r(), .vga_g(), .vga_b(), .vga_hs_n(), .vga_vs_n(), .vga_blank(),
        .ps2_clk(ps2_clk), .ps2_data(ps2_data), .joy1_n(6'h3f), .joy2_n(6'h3f),
        .audio_l(), .audio_r(),
        .sd_cs_n(), .sd_sck(), .sd_mosi(), .sd_miso(1'b1),
        .esp_txd(1'b1), .esp_rxd(),
        .pending_profile_id(4'd0), .pending_ram_size_id(2'd0), .pending_timing_id(3'd0),
        .pending_paging_id(3'd0), .pending_rom_set_id(16'd0), .pending_rom_valid_mask(4'd0),
        .pending_psg_enable(1'b0), .pending_disk_kind(2'd0), .pending_input_map_id(2'd0),
        .pending_joy1_b_map(2'd0), .pending_joy2_b_map(2'd0),
        .pending_tap_mounted(1'b0), .pending_tap_base(22'd0), .pending_tap_length(32'd0),
        .boot_commit_valid(1'b0), .boot_commit_ready(), .boot_stage_ok(1'b0),
        .boot_ram_init_ok(1'b0), .boot_publish(), .boot_commit_done(), .boot_error(),
        .boot_recovery(), .loader_diag_active(1'b0), .loader_diag_code(8'd0),
        .ext_ld_mem_req(1'b0), .ext_ld_mem_accept(), .ext_ld_mem_addr(22'd0),
        .ext_ld_mem_we(1'b0), .ext_ld_mem_wdata(8'd0), .ext_ld_mem_rvalid(),
        .ext_ld_mem_rdata(), .mem_ready(mem_ready), .clocks_ready(clocks_ready),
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

    task ps2_send_bit;
        input val;
        begin
            ps2_data = val;
            repeat (24) @(posedge clk_sys);
            ps2_clk = 1'b0;
            repeat (40) @(posedge clk_sys);
            ps2_clk = 1'b1;
            repeat (24) @(posedge clk_sys);
        end
    endtask

    task ps2_send_byte;
        input [7:0] b;
        integer k;
        begin
            ps2_send_bit(1'b0);
            for (k = 0; k < 8; k = k + 1)
                ps2_send_bit(b[k]);
            ps2_send_bit(~^b);
            ps2_send_bit(1'b1);
            ps2_data = 1'b1;
        end
    endtask

    integer i, p;
    reg [15:0] loop_pc;
    reg [7:0] f4, f5, f6, f7;
    reg [15:0] saved_af, saved_bc, saved_de, saved_hl, saved_ix, saved_iy;
    reg [15:0] saved_af2, saved_bc2, saved_de2, saved_hl2, saved_sp, saved_pc;
    reg [7:0] saved_i, saved_iff2, saved_r, saved_ay0, saved_ay7, saved_flag;

    task emit_guest;
        input [7:0] b;
        begin
            write_sdram_byte(22'h008000 + p[21:0], b);
            p = p + 1;
        end
    endtask

    initial begin
        // 1. Boot ROM at 0x0000:
        //    0000: DB DA          IN A, (DAh)
        //    0002: E6 38          AND 38h
        //    0004: FE 38          CP 38h
        //    0006: 20 F8          JR NZ, 0000
        //    0008: DB F6          IN A, (F6h)
        //    000A: E6 20          AND 20h (nmi_frozen?)
        //    000C: 20 18          JR NZ, 0026h (frozen_capture)
        //    -- Cold boot: configure Sinclair 128K (ram=2, timing=1, paging=2 -> 8Ah;
        //       profile=3, mask=0011 -> 33h; psg=1 -> 80h; joy2b=00h) and commit!
        //    000E: 3E 8A          LD A, 8Ah
        //    0010: D3 DA          OUT (DAh), A
        //    0012: 3E 33          LD A, 33h
        //    0014: D3 DB          OUT (DBh), A
        //    0016: 3E 80          LD A, 80h
        //    0018: D3 DC          OUT (DCh), A
        //    001A: 3E 00          LD A, 00h
        //    001C: D3 ED          OUT (EDh), A
        //    001E: 3E 07          LD A, 07h
        //    0020: D3 DE          OUT (DEh), A
        //    0022: 18 FE          JR $
        //    0024: 00 00          NOP NOP
        //    -- frozen_capture (0026h): read F4h..F7h -> 6000h..6003h, write A5h -> 6004h
        //    0026: DB F4          IN A, (F4h)
        //    0028: 32 00 60       LD (6000h), A
        //    002B: DB F5          IN A, (F5h)
        //    002D: 32 01 60       LD (6001h), A
        //    0030: DB F6          IN A, (F6h)
        //    0032: 32 02 60       LD (6002h), A
        //    0035: DB F7          IN A, (F7h)
        //    0037: 32 03 60       LD (6003h), A
        //    003A: 3E A5          LD A, A5h
        //    003C: 32 04 60       LD (6004h), A
        //    003F: 18 FE          JR $
        dut.boot_adapter.boot_rom[8'h00] = 8'hdb; dut.boot_adapter.boot_rom[8'h01] = 8'hda;
        dut.boot_adapter.boot_rom[8'h02] = 8'he6; dut.boot_adapter.boot_rom[8'h03] = 8'h38;
        dut.boot_adapter.boot_rom[8'h04] = 8'hfe; dut.boot_adapter.boot_rom[8'h05] = 8'h38;
        dut.boot_adapter.boot_rom[8'h06] = 8'h20; dut.boot_adapter.boot_rom[8'h07] = 8'hf8;
        dut.boot_adapter.boot_rom[8'h08] = 8'hdb; dut.boot_adapter.boot_rom[8'h09] = 8'hf6;
        dut.boot_adapter.boot_rom[8'h0a] = 8'he6; dut.boot_adapter.boot_rom[8'h0b] = 8'h20;
        dut.boot_adapter.boot_rom[8'h0c] = 8'h20; dut.boot_adapter.boot_rom[8'h0d] = 8'h18;
        dut.boot_adapter.boot_rom[8'h0e] = 8'h3e; dut.boot_adapter.boot_rom[8'h0f] = 8'h8a;
        dut.boot_adapter.boot_rom[8'h10] = 8'hd3; dut.boot_adapter.boot_rom[8'h11] = 8'hda;
        dut.boot_adapter.boot_rom[8'h12] = 8'h3e; dut.boot_adapter.boot_rom[8'h13] = 8'h33;
        dut.boot_adapter.boot_rom[8'h14] = 8'hd3; dut.boot_adapter.boot_rom[8'h15] = 8'hdb;
        dut.boot_adapter.boot_rom[8'h16] = 8'h3e; dut.boot_adapter.boot_rom[8'h17] = 8'h80;
        dut.boot_adapter.boot_rom[8'h18] = 8'hd3; dut.boot_adapter.boot_rom[8'h19] = 8'hdc;
        dut.boot_adapter.boot_rom[8'h1a] = 8'h3e; dut.boot_adapter.boot_rom[8'h1b] = 8'h00;
        dut.boot_adapter.boot_rom[8'h1c] = 8'hd3; dut.boot_adapter.boot_rom[8'h1d] = 8'hed;
        dut.boot_adapter.boot_rom[8'h1e] = 8'h3e; dut.boot_adapter.boot_rom[8'h1f] = 8'h07;
        dut.boot_adapter.boot_rom[8'h20] = 8'hd3; dut.boot_adapter.boot_rom[8'h21] = 8'hde;
        dut.boot_adapter.boot_rom[8'h22] = 8'h18; dut.boot_adapter.boot_rom[8'h23] = 8'hfe;
        dut.boot_adapter.boot_rom[8'h24] = 8'h00; dut.boot_adapter.boot_rom[8'h25] = 8'h00;
        dut.boot_adapter.boot_rom[8'h26] = 8'hdb; dut.boot_adapter.boot_rom[8'h27] = 8'hf4;
        dut.boot_adapter.boot_rom[8'h28] = 8'h32; dut.boot_adapter.boot_rom[8'h29] = 8'h00; dut.boot_adapter.boot_rom[8'h2a] = 8'h60;
        dut.boot_adapter.boot_rom[8'h2b] = 8'hdb; dut.boot_adapter.boot_rom[8'h2c] = 8'hf5;
        dut.boot_adapter.boot_rom[8'h2d] = 8'h32; dut.boot_adapter.boot_rom[8'h2e] = 8'h01; dut.boot_adapter.boot_rom[8'h2f] = 8'h60;
        dut.boot_adapter.boot_rom[8'h30] = 8'hdb; dut.boot_adapter.boot_rom[8'h31] = 8'hf6;
        dut.boot_adapter.boot_rom[8'h32] = 8'h32; dut.boot_adapter.boot_rom[8'h33] = 8'h02; dut.boot_adapter.boot_rom[8'h34] = 8'h60;
        dut.boot_adapter.boot_rom[8'h35] = 8'hdb; dut.boot_adapter.boot_rom[8'h36] = 8'hf7;
        dut.boot_adapter.boot_rom[8'h37] = 8'h32; dut.boot_adapter.boot_rom[8'h38] = 8'h03; dut.boot_adapter.boot_rom[8'h39] = 8'h60;
        dut.boot_adapter.boot_rom[8'h3a] = 8'h3e; dut.boot_adapter.boot_rom[8'h3b] = 8'ha5;
        dut.boot_adapter.boot_rom[8'h3c] = 8'h32; dut.boot_adapter.boot_rom[8'h3d] = 8'h04; dut.boot_adapter.boot_rom[8'h3e] = 8'h60;
        dut.boot_adapter.boot_rom[8'h3f] = 8'h18; dut.boot_adapter.boot_rom[8'h40] = 8'hfe;

        // 2. Stage guest ROM slot 0 (0x030000): JP 8000h; slot 1 (0x034000): zeros
        for (i = 0; i < 64; i = i + 1) begin
            write_sdram_byte(22'h030000 + i[21:0], 8'h00);
            write_sdram_byte(22'h034000 + i[21:0], 8'h00);
        end
        write_sdram_byte(22'h030000, 8'hc3);
        write_sdram_byte(22'h030001, 8'h00);
        write_sdram_byte(22'h030002, 8'h80);

        // Clear boot RAM sentinel area
        for (i = 0; i < 16; i = i + 1)
            write_sdram_byte(22'h040000 + i[21:0], 8'h00);

        // 3. Stage the NMI register-saver stub at SDRAM 0x04A100..0x04A1FF
        for (i = 0; i < 256; i = i + 1)
            write_sdram_byte(22'h04a100 + i[21:0], 8'h00);
        // 0066: LD (00DCh), SP
        write_sdram_byte(22'h04a166, 8'hed); write_sdram_byte(22'h04a167, 8'h73);
        write_sdram_byte(22'h04a168, 8'hdc); write_sdram_byte(22'h04a169, 8'h00);
        // 006A: LD SP, 00D4h
        write_sdram_byte(22'h04a16a, 8'h31); write_sdram_byte(22'h04a16b, 8'hd4); write_sdram_byte(22'h04a16c, 8'h00);
        // 006D: PUSH AF, BC, DE, HL, IX, IY
        write_sdram_byte(22'h04a16d, 8'hf5);
        write_sdram_byte(22'h04a16e, 8'hc5);
        write_sdram_byte(22'h04a16f, 8'hd5);
        write_sdram_byte(22'h04a170, 8'he5);
        write_sdram_byte(22'h04a171, 8'hdd); write_sdram_byte(22'h04a172, 8'he5);
        write_sdram_byte(22'h04a173, 8'hfd); write_sdram_byte(22'h04a174, 8'he5);
        // 0075: EXX; PUSH BC, DE, HL; EX AF, AF'; PUSH AF
        write_sdram_byte(22'h04a175, 8'hd9);
        write_sdram_byte(22'h04a176, 8'hc5);
        write_sdram_byte(22'h04a177, 8'hd5);
        write_sdram_byte(22'h04a178, 8'he5);
        write_sdram_byte(22'h04a179, 8'h08);
        write_sdram_byte(22'h04a17a, 8'hf5);
        // 007B: LD A, R; LD (00D6h), A
        write_sdram_byte(22'h04a17b, 8'hed); write_sdram_byte(22'h04a17c, 8'h5f);
        write_sdram_byte(22'h04a17d, 8'h32); write_sdram_byte(22'h04a17e, 8'hd6); write_sdram_byte(22'h04a17f, 8'h00);
        // 0080: LD A, I; LD SP, 00D6h; PUSH AF (00D4=IFF2_flags, 00D5=I)
        write_sdram_byte(22'h04a180, 8'hed); write_sdram_byte(22'h04a181, 8'h57);
        write_sdram_byte(22'h04a182, 8'h31); write_sdram_byte(22'h04a183, 8'hd6); write_sdram_byte(22'h04a184, 8'h00);
        write_sdram_byte(22'h04a185, 8'hf5);
        // 0086: LD SP, (00DCh); POP HL; LD (00DAh), HL; LD (00D8h), SP
        write_sdram_byte(22'h04a186, 8'hed); write_sdram_byte(22'h04a187, 8'h7b);
        write_sdram_byte(22'h04a188, 8'hdc); write_sdram_byte(22'h04a189, 8'h00);
        write_sdram_byte(22'h04a18a, 8'he1);
        write_sdram_byte(22'h04a18b, 8'h22); write_sdram_byte(22'h04a18c, 8'hda); write_sdram_byte(22'h04a18d, 8'h00);
        write_sdram_byte(22'h04a18e, 8'hed); write_sdram_byte(22'h04a18f, 8'h73);
        write_sdram_byte(22'h04a190, 8'hd8); write_sdram_byte(22'h04a191, 8'h00);
        // 0092: Read AY R0..R15 -> 00E0h..00EFh
        write_sdram_byte(22'h04a192, 8'h21); write_sdram_byte(22'h04a193, 8'he0); write_sdram_byte(22'h04a194, 8'h00);
        write_sdram_byte(22'h04a195, 8'h1e); write_sdram_byte(22'h04a196, 8'h00);
        write_sdram_byte(22'h04a197, 8'h01); write_sdram_byte(22'h04a198, 8'hfd); write_sdram_byte(22'h04a199, 8'hff);
        write_sdram_byte(22'h04a19a, 8'hed); write_sdram_byte(22'h04a19b, 8'h59);
        write_sdram_byte(22'h04a19c, 8'hed); write_sdram_byte(22'h04a19d, 8'h78);
        write_sdram_byte(22'h04a19e, 8'h77);
        write_sdram_byte(22'h04a19f, 8'h23);
        write_sdram_byte(22'h04a1a0, 8'h1c);
        write_sdram_byte(22'h04a1a1, 8'h7b);
        write_sdram_byte(22'h04a1a2, 8'hfe); write_sdram_byte(22'h04a1a3, 8'h10);
        write_sdram_byte(22'h04a1a4, 8'h20); write_sdram_byte(22'h04a1a5, 8'hf4);
        // 00A6: LD A, 01h; LD (00F0h), A; JP 00FEh
        write_sdram_byte(22'h04a1a6, 8'h3e); write_sdram_byte(22'h04a1a7, 8'h01);
        write_sdram_byte(22'h04a1a8, 8'h32); write_sdram_byte(22'h04a1a9, 8'hf0); write_sdram_byte(22'h04a1aa, 8'h00);
        write_sdram_byte(22'h04a1ab, 8'hc3); write_sdram_byte(22'h04a1ac, 8'hfe); write_sdram_byte(22'h04a1ad, 8'h00);
        // 00FE: JR $
        write_sdram_byte(22'h04a1fe, 8'h18); write_sdram_byte(22'h04a1ff, 8'hfe);

        // 4. Preload guest program at 0x8000 (Bank 2 = SDRAM 0x008000)
        for (i = 0; i < 256; i = i + 1)
            write_sdram_byte(22'h008100 + i[21:0], 8'h00);
        p = 0;
        // DI; LD SP, 9000h
        emit_guest(8'hf3);
        emit_guest(8'h31); emit_guest(8'h00); emit_guest(8'h90);
        // Write RAM canaries DE AD BE EF at 8100..8103
        emit_guest(8'h3e); emit_guest(8'hde); emit_guest(8'h32); emit_guest(8'h00); emit_guest(8'h81);
        emit_guest(8'h3e); emit_guest(8'had); emit_guest(8'h32); emit_guest(8'h01); emit_guest(8'h81);
        emit_guest(8'h3e); emit_guest(8'hbe); emit_guest(8'h32); emit_guest(8'h02); emit_guest(8'h81);
        emit_guest(8'h3e); emit_guest(8'hef); emit_guest(8'h32); emit_guest(8'h03); emit_guest(8'h81);
        // Border=3, beeper=1, mic=0 -> OUT (FEh), 13h
        emit_guest(8'h3e); emit_guest(8'h13); emit_guest(8'hd3); emit_guest(8'hfe);
        // 7FFDh = 15h (bank 5, ROM 1)
        emit_guest(8'h01); emit_guest(8'hfd); emit_guest(8'h7f);
        emit_guest(8'h3e); emit_guest(8'h15); emit_guest(8'hed); emit_guest(8'h79);
        // AY R0=34h, R7=38h, then select reg 5
        emit_guest(8'h01); emit_guest(8'hfd); emit_guest(8'hff);
        emit_guest(8'h3e); emit_guest(8'h00); emit_guest(8'hed); emit_guest(8'h79);
        emit_guest(8'h06); emit_guest(8'hbf);
        emit_guest(8'h3e); emit_guest(8'h34); emit_guest(8'hed); emit_guest(8'h79);
        emit_guest(8'h06); emit_guest(8'hff);
        emit_guest(8'h3e); emit_guest(8'h07); emit_guest(8'hed); emit_guest(8'h79);
        emit_guest(8'h06); emit_guest(8'hbf);
        emit_guest(8'h3e); emit_guest(8'h38); emit_guest(8'hed); emit_guest(8'h79);
        emit_guest(8'h06); emit_guest(8'hff);
        emit_guest(8'h3e); emit_guest(8'h05); emit_guest(8'hed); emit_guest(8'h79);
        // IM 2; LD A, 3Bh; LD I, A
        emit_guest(8'hed); emit_guest(8'h5e);
        emit_guest(8'h3e); emit_guest(8'h3b); emit_guest(8'hed); emit_guest(8'h47);
        // Load alternate registers: BC'=5566, DE'=3344, HL'=1122, AF'=7788
        emit_guest(8'h01); emit_guest(8'h66); emit_guest(8'h55);
        emit_guest(8'h11); emit_guest(8'h44); emit_guest(8'h33);
        emit_guest(8'h21); emit_guest(8'h22); emit_guest(8'h11);
        emit_guest(8'hd9); // EXX
        emit_guest(8'h01); emit_guest(8'h88); emit_guest(8'h77);
        emit_guest(8'hc5); // PUSH BC -> 77 88
        emit_guest(8'hf1); // POP AF -> A=77, F=88
        emit_guest(8'h08); // EX AF, AF'
        // Load main registers: IX=4321, IY=5C3A, AF=AA55, BC=DDEE, DE=BBCC, HL=99AA
        emit_guest(8'hdd); emit_guest(8'h21); emit_guest(8'h21); emit_guest(8'h43);
        emit_guest(8'hfd); emit_guest(8'h21); emit_guest(8'h3a); emit_guest(8'h5c);
        // Signal ready: LD A, 5Ah; LD (8104h), A
        emit_guest(8'h3e); emit_guest(8'h5a); emit_guest(8'h32); emit_guest(8'h04); emit_guest(8'h81);
        // Set AF=AA55 via PUSH/POP, then load BC/DE/HL cleanly
        emit_guest(8'h01); emit_guest(8'h55); emit_guest(8'haa);
        emit_guest(8'hc5); emit_guest(8'hf1);
        emit_guest(8'h01); emit_guest(8'hee); emit_guest(8'hdd);
        emit_guest(8'h11); emit_guest(8'hcc); emit_guest(8'hbb);
        emit_guest(8'h21); emit_guest(8'haa); emit_guest(8'h99);
        // EI; JR $
        emit_guest(8'hfb);
        loop_pc = 16'h8000 + p[15:0];
        emit_guest(8'h18); emit_guest(8'hfe);

        #200000;
        rst_n = 1'b1;

        // Wait for guest release
        for (i = 0; i < 400000 && (boot_overlay || !cfg_valid); i = i + 1)
            @(posedge clk_sys);
        if (boot_overlay || !cfg_valid)
            $fatal(1, "Timed out waiting for cold boot commit");

        // Wait for guest to signal ready (8104h == 5Ah) and settle into JR $ loop
        for (i = 0; i < 200000 && read_sdram_byte(22'h008104) !== 8'h5a; i = i + 1)
            @(posedge clk_sys);
        if (read_sdram_byte(22'h008104) !== 8'h5a)
            $fatal(1, "Guest did not reach ready state");
        repeat (5000) @(posedge clk_sys);

        // Send real PS/2 Set-2 F8 make (0x0A) + break (0xF0, 0x0A)
        ps2_send_byte(8'h0a);
        ps2_send_byte(8'hf0);
        ps2_send_byte(8'h0a);

        // Wait for NMI stub to execute and return to boot_overlay, then boot_rom captures F4h..F7h
        for (i = 0; i < 500000 && read_sdram_byte(22'h040004) !== 8'ha5; i = i + 1)
            @(posedge clk_sys);
        if (read_sdram_byte(22'h040004) !== 8'ha5)
            $fatal(1, "Timed out waiting for NMI return to boot_overlay (boot_overlay=%b nmi_armed=%b nmi_ov=%b nmi_done_sent=%b)",
                   boot_overlay, dut.core.nmi_armed, dut.core.nmi_overlay, dut.core.nmi_done_sent);

        if (!boot_overlay)
            $fatal(1, "Expected boot_overlay=1 after NMI return");

        // Verify F4h..F7h hardware readback latches
        f4 = read_sdram_byte(22'h040000);
        f5 = read_sdram_byte(22'h040001);
        f6 = read_sdram_byte(22'h040002);
        f7 = read_sdram_byte(22'h040003);
        if (f4 !== 8'h15 || f5 !== 8'h00 || f6 !== 8'hab || f7 !== 8'h15)
            $fatal(1, "Readback mismatch: F4=%02x (exp 15) F5=%02x (exp 00) F6=%02x (exp ab) F7=%02x (exp 15)",
                   f4, f5, f6, f7);

        // Verify saved Z80 register frame at SDRAM 0x04A1C0..0x04A1DF
        saved_af2  = {read_sdram_byte(22'h04a1c1), read_sdram_byte(22'h04a1c0)};
        saved_hl2  = {read_sdram_byte(22'h04a1c3), read_sdram_byte(22'h04a1c2)};
        saved_de2  = {read_sdram_byte(22'h04a1c5), read_sdram_byte(22'h04a1c4)};
        saved_bc2  = {read_sdram_byte(22'h04a1c7), read_sdram_byte(22'h04a1c6)};
        saved_iy   = {read_sdram_byte(22'h04a1c9), read_sdram_byte(22'h04a1c8)};
        saved_ix   = {read_sdram_byte(22'h04a1cb), read_sdram_byte(22'h04a1ca)};
        saved_hl   = {read_sdram_byte(22'h04a1cd), read_sdram_byte(22'h04a1cc)};
        saved_de   = {read_sdram_byte(22'h04a1cf), read_sdram_byte(22'h04a1ce)};
        saved_bc   = {read_sdram_byte(22'h04a1d1), read_sdram_byte(22'h04a1d0)};
        saved_af   = {read_sdram_byte(22'h04a1d3), read_sdram_byte(22'h04a1d2)};
        saved_iff2 = read_sdram_byte(22'h04a1d4);
        saved_i    = read_sdram_byte(22'h04a1d5);
        saved_r    = read_sdram_byte(22'h04a1d6);
        saved_sp   = {read_sdram_byte(22'h04a1d9), read_sdram_byte(22'h04a1d8)};
        saved_pc   = {read_sdram_byte(22'h04a1db), read_sdram_byte(22'h04a1da)};
        saved_ay0  = read_sdram_byte(22'h04a1e0);
        saved_ay7  = read_sdram_byte(22'h04a1e7);
        saved_flag = read_sdram_byte(22'h04a1f0);

        if (saved_af !== 16'haa55 || saved_bc !== 16'hddee || saved_de !== 16'hbbcc ||
            saved_hl !== 16'h99aa || saved_ix !== 16'h4321 || saved_iy !== 16'h5c3a ||
            saved_af2 !== 16'h7788 || saved_bc2 !== 16'h5566 || saved_de2 !== 16'h3344 ||
            saved_hl2 !== 16'h1122 || saved_i !== 8'h3b || (saved_iff2 & 8'h04) !== 8'h04 ||
            saved_sp !== 16'h9000 || saved_pc !== loop_pc) begin
            $fatal(1, "Saved regs mismatch: AF=%04x BC=%04x DE=%04x HL=%04x IX=%04x IY=%04x AF'=%04x BC'=%04x DE'=%04x HL'=%04x I=%02x IFF2=%02x SP=%04x PC=%04x(exp %04x)",
                   saved_af, saved_bc, saved_de, saved_hl, saved_ix, saved_iy,
                   saved_af2, saved_bc2, saved_de2, saved_hl2, saved_i, saved_iff2,
                   saved_sp, saved_pc, loop_pc);
        end

        if (saved_ay0 !== 8'h34 || saved_ay7 !== 8'h38 || saved_flag !== 8'h01)
            $fatal(1, "Saved AY/flag mismatch: AY0=%02x AY7=%02x flag=%02x", saved_ay0, saved_ay7, saved_flag);

        // Verify guest RAM canaries preserved
        if (read_sdram_byte(22'h008100) !== 8'hde ||
            read_sdram_byte(22'h008101) !== 8'had ||
            read_sdram_byte(22'h008102) !== 8'hbe ||
            read_sdram_byte(22'h008103) !== 8'hef)
            $fatal(1, "Guest RAM canaries corrupted");

        if (cpu_mem_deadline_miss)
            $fatal(1, "Unexpected cpu_mem_deadline_miss");

        $display("PASS RTL phase3_nmi_tb: PS/2 F8 -> T80pa NMI stub -> SDRAM regs/AY saved, F4=%02x F5=%02x F6=%02x F7=%02x, PC=%04x SP=%04x R=%02x, guest RAM intact",
                 f4, f5, f6, f7, saved_pc, saved_sp, saved_r);
        $finish;
    end
endmodule
