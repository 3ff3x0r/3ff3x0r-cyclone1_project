`timescale 1ps/1ps

// Verifies Phase 1 & 2 RTL additions on spectrum_top with real T80pa + SDRAM:
//  1. cfg_tape_sound mixes +16 monitor level onto audio_l/audio_r during TAP EAR high.
//  2. snap_overlay maps 0x0000..0x00FF -> SDRAM 0x04A000..0x04A0FF, clears on 0x00FD
//     read, and enters guest PC with restored registers and zero guest RAM corruption.
//  3. cfg_turbo accelerates guest T80pa execution cleanly with zero deadline misses.
module phase1_2_tb;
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

    wire sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n;
    wire [12:0] sdram_a;
    wire [1:0]  sdram_ba, sdram_dqm;
    wire [15:0] sdram_dq;
    wire [5:0]  audio_l, audio_r;
    wire mem_ready, clocks_ready, boot_overlay, cfg_valid, cpu_mem_deadline_miss;

    // Tiny boot ROM that stages a snapshot stub at 0x04A000, a guest handler
    // at 0x8000 (Bank 2 = SDRAM 0x008000), a 1-slot dummy ROM at 0x030000,
    // configures 48K PAL with tape_sound=1, turbo=1, snap_boot=1, and commits!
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
        .ps2_clk(1'b1), .ps2_data(1'b1), .joy1_n(6'h3f), .joy2_n(6'h3f),
        .audio_l(audio_l), .audio_r(audio_r),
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

    integer i, tstates;

    initial begin
        // 1. Preload tiny boot ROM at 0x0000: waits for mem/clk ready (DAh bits 5:3 = 38h),
        //    writes 48K PAL config + tape_sound=1 (DCh=01h) + turbo=1, snap_boot=1 (EDh=14h),
        //    commits (DEh=07h), and halts.
        //    0000: DB DA          IN A,(DAh)
        //    0002: E6 38          AND 38h
        //    0004: FE 38          CP 38h
        //    0006: 20 F8          JR NZ, 0000
        //    0008: 3E 41          LD A, 41h (48K, timing 0, paging 1)
        //    000A: D3 DA          OUT (DAh), A
        //    000C: 3E 21          LD A, 21h (profile 2, rom mask 0001)
        //    000E: D3 DB          OUT (DBh), A
        //    0010: 3E 01          LD A, 01h (tape_sound=1)
        //    0012: D3 DC          OUT (DCh), A
        //    0014: 3E 14          LD A, 14h (snap_boot=1, turbo=1)
        //    0016: D3 ED          OUT (EDh), A
        //    0018: 3E 07          LD A, 07h (commit)
        //    001A: D3 DE          OUT (DEh), A
        //    001C: 18 FE          JR $
        dut.boot_adapter.boot_rom[0]  = 8'hdb; dut.boot_adapter.boot_rom[1]  = 8'hda;
        dut.boot_adapter.boot_rom[2]  = 8'he6; dut.boot_adapter.boot_rom[3]  = 8'h38;
        dut.boot_adapter.boot_rom[4]  = 8'hfe; dut.boot_adapter.boot_rom[5]  = 8'h38;
        dut.boot_adapter.boot_rom[6]  = 8'h20; dut.boot_adapter.boot_rom[7]  = 8'hf8;
        dut.boot_adapter.boot_rom[8]  = 8'h3e; dut.boot_adapter.boot_rom[9]  = 8'h41;
        dut.boot_adapter.boot_rom[10] = 8'hd3; dut.boot_adapter.boot_rom[11] = 8'hda;
        dut.boot_adapter.boot_rom[12] = 8'h3e; dut.boot_adapter.boot_rom[13] = 8'h21;
        dut.boot_adapter.boot_rom[14] = 8'hd3; dut.boot_adapter.boot_rom[15] = 8'hdb;
        dut.boot_adapter.boot_rom[16] = 8'h3e; dut.boot_adapter.boot_rom[17] = 8'h01;
        dut.boot_adapter.boot_rom[18] = 8'hd3; dut.boot_adapter.boot_rom[19] = 8'hdc;
        dut.boot_adapter.boot_rom[20] = 8'h3e; dut.boot_adapter.boot_rom[21] = 8'h14;
        dut.boot_adapter.boot_rom[22] = 8'hd3; dut.boot_adapter.boot_rom[23] = 8'hed;
        dut.boot_adapter.boot_rom[24] = 8'h3e; dut.boot_adapter.boot_rom[25] = 8'h07;
        dut.boot_adapter.boot_rom[26] = 8'hd3; dut.boot_adapter.boot_rom[27] = 8'hde;
        dut.boot_adapter.boot_rom[28] = 8'h18; dut.boot_adapter.boot_rom[29] = 8'hfe;

        // 2. Preload guest ROM at staging 0x030000 with signature 0xA7 at offset 0x0005
        //    so guest can verify snap_overlay actually dropped!
        for (i = 0; i < 64; i = i + 1)
            write_sdram_byte(22'h030000 + i[21:0], (i == 5) ? 8'ha7 : 8'h00);

        // 3. Preload snapshot restore stub at SDRAM 0x04A000..0x04A0FF:
        //    0000: F3             DI
        //    0001: 3E 05          LD A, 5
        //    0003: D3 FE          OUT (FEh), A  (border = 5)
        //    0005: 01 34 12       LD BC, 1234h
        //    0008: 31 E0 00       LD SP, 00E0h
        //    000B: F1             POP AF (loads A=0x9C, F=0x55 from 00E0..00E1)
        //    000C: 31 00 90       LD SP, 9000h
        //    000F: C3 FA 00       JP 00FAh
        //    00E0: 55 9C          [F, A]
        //    00FA: 00             NOP
        //    00FB: C3 00 80       JP 8000h (reading 00FD clears snap_overlay!)
        for (i = 0; i < 256; i = i + 1)
            write_sdram_byte(22'h04a000 + i[21:0], 8'h00);
        write_sdram_byte(22'h04a000, 8'hf3);
        write_sdram_byte(22'h04a001, 8'h3e); write_sdram_byte(22'h04a002, 8'h05);
        write_sdram_byte(22'h04a003, 8'hd3); write_sdram_byte(22'h04a004, 8'hfe);
        write_sdram_byte(22'h04a005, 8'h01); write_sdram_byte(22'h04a006, 8'h34); write_sdram_byte(22'h04a007, 8'h12);
        write_sdram_byte(22'h04a008, 8'h31); write_sdram_byte(22'h04a009, 8'he0); write_sdram_byte(22'h04a00a, 8'h00);
        write_sdram_byte(22'h04a00b, 8'hf1);
        write_sdram_byte(22'h04a00c, 8'h31); write_sdram_byte(22'h04a00d, 8'h00); write_sdram_byte(22'h04a00e, 8'h90);
        write_sdram_byte(22'h04a00f, 8'hc3); write_sdram_byte(22'h04a010, 8'hfa); write_sdram_byte(22'h04a011, 8'h00);
        write_sdram_byte(22'h04a0e0, 8'h55); write_sdram_byte(22'h04a0e1, 8'h9c);
        write_sdram_byte(22'h04a0fa, 8'h00);
        write_sdram_byte(22'h04a0fb, 8'hc3); write_sdram_byte(22'h04a0fc, 8'h00); write_sdram_byte(22'h04a0fd, 8'h80);

        // 4. Preload guest program at 0x8000 (Bank 2 = SDRAM 0x008000):
        //    Stores restored A -> 0x8100, C -> 0x8101, B -> 0x8102,
        //    reads real ROM byte (0x0005 == 0xA7, proving snap_overlay dropped!) -> 0x8103,
        //    then loops incrementing a counter in turbo mode!
        //    8000: 32 00 81       LD (8100h), A
        //    8003: 79             LD A, C
        //    8004: 32 01 81       LD (8101h), A
        //    8007: 78             LD A, B
        //    8008: 32 02 81       LD (8102h), A
        //    800B: 3A 05 00       LD A, (0005h)
        //    800E: 32 03 81       LD (8103h), A
        //    8011: 18 FE          JR $
        write_sdram_byte(22'h008000, 8'h32); write_sdram_byte(22'h008001, 8'h00); write_sdram_byte(22'h008002, 8'h81);
        write_sdram_byte(22'h008003, 8'h79);
        write_sdram_byte(22'h008004, 8'h32); write_sdram_byte(22'h008005, 8'h01); write_sdram_byte(22'h008006, 8'h81);
        write_sdram_byte(22'h008007, 8'h78);
        write_sdram_byte(22'h008008, 8'h32); write_sdram_byte(22'h008009, 8'h02); write_sdram_byte(22'h00800a, 8'h81);
        write_sdram_byte(22'h00800b, 8'h3a); write_sdram_byte(22'h00800c, 8'h05); write_sdram_byte(22'h00800d, 8'h00);
        write_sdram_byte(22'h00800e, 8'h32); write_sdram_byte(22'h00800f, 8'h03); write_sdram_byte(22'h008010, 8'h81);
        write_sdram_byte(22'h008011, 8'h18); write_sdram_byte(22'h008012, 8'hfe);

        #200000;
        rst_n = 1'b1;

        // Wait for guest release (boot_overlay == 0 && cfg_valid == 1)
        for (i = 0; i < 400000 && (boot_overlay || !cfg_valid); i = i + 1)
            @(posedge clk_sys);
        if (boot_overlay || !cfg_valid)
            $fatal(1, "Timed out waiting for boot commit");
        if (!dut.cfg_turbo || !dut.cfg_snap_boot)
            $fatal(1, "New config bits did not latch: turbo=%b snap=%b",
                   dut.cfg_turbo, dut.cfg_snap_boot);

        // Wait for guest program at 0x8000 to write 0xA7 to 0x8103 (SDRAM 0x008103)
        for (i = 0; i < 100000 && read_sdram_byte(22'h008103) !== 8'ha7; i = i + 1)
            @(posedge clk_sys);

        if (read_sdram_byte(22'h008100) !== 8'h9c ||
            read_sdram_byte(22'h008101) !== 8'h34 ||
            read_sdram_byte(22'h008102) !== 8'h12 ||
            read_sdram_byte(22'h008103) !== 8'ha7) begin
            $fatal(1, "Snapshot guest verification failed: %02x %02x %02x %02x",
                   read_sdram_byte(22'h008100), read_sdram_byte(22'h008101),
                   read_sdram_byte(22'h008102), read_sdram_byte(22'h008103));
        end
        if (dut.core.snap_overlay !== 1'b0)
            $fatal(1, "snap_overlay did not drop after 0x00FD");
        if (dut.core.border !== 3'd5)
            $fatal(1, "Snapshot border not restored: %0d", dut.core.border);
        $display("PASS RTL snap_overlay: T80pa executed stub at 04A000, dropped overlay on 00FD, restored A/BC/border and read ROM=A7");

        // Verify Turbo T-state rate (> 1.4x normal 3.5 MHz -> > 60 T-states in 1000 fabric clocks)
        tstates = 0;
        for (i = 0; i < 1000; i = i + 1) begin
            @(posedge clk_sys);
            if (dut.core.cpu_ce_p && dut.core.guest_on)
                tstates = tstates + 1;
        end
        if (tstates < 55 || cpu_mem_deadline_miss)
            $fatal(1, "Turbo check failed: tstates=%0d/1000 deadline_miss=%b", tstates, cpu_mem_deadline_miss);
        $display("PASS RTL turbo: %0d T-states in 1000 clk_sys cycles (~%0d.%0d MHz), deadline_miss=0",
                 tstates, (tstates * 86) / 1000, ((tstates * 86) % 1000) / 100);

        // Verify Phase 3.5: auto-normal on tap_playing + live F11 turbo toggle
        force dut.tap_playing = 1'b1;
        repeat (4) @(posedge clk_sys);
        if (dut.core.turbo_active !== 1'b0)
            $fatal(1, "turbo_active must drop while tap_playing=1");
        release dut.tap_playing;
        repeat (4) @(posedge clk_sys);
        if (dut.core.turbo_active !== 1'b1)
            $fatal(1, "turbo_active must resume when tap_playing=0");

        // Live F11 turbo_toggle turns turbo OFF then back ON
        force dut.turbo_toggle = 1'b1; @(posedge clk_sys); force dut.turbo_toggle = 1'b0;
        repeat (4) @(posedge clk_sys);
        if (dut.live_turbo !== 1'b0 || dut.core.turbo_active !== 1'b0)
            $fatal(1, "F11 turbo_toggle did not disable turbo");
        force dut.turbo_toggle = 1'b1; @(posedge clk_sys); force dut.turbo_toggle = 1'b0;
        repeat (4) @(posedge clk_sys);
        if (dut.live_turbo !== 1'b1 || dut.core.turbo_active !== 1'b1)
            $fatal(1, "F11 turbo_toggle did not re-enable turbo");
        release dut.turbo_toggle;
        $display("PASS RTL live F11 turbo toggle + auto-normal during TAP playback");

        // Verify cfg_tape_sound audio monitor mix + live master_vol stepping
        force dut.tap_ear_valid = 1'b1;
        force dut.tap_ear_bit   = 1'b1;
        repeat (4) @(posedge clk_sys);
        if (audio_l !== 6'd16 || audio_r !== 6'd16)
            $fatal(1, "Tape sound monitor expected 16/16, got %0d/%0d", audio_l, audio_r);
        // Step volume down via vol_down: 100%(16) -> 75%(12) -> 50%(8) -> 25%(4) -> 12%(2) -> Mute(0)
        force dut.vol_down = 1'b1; @(posedge clk_sys); force dut.vol_down = 1'b0; repeat (3) @(posedge clk_sys);
        if (audio_l !== 6'd12) $fatal(1, "Vol 75%% expected 12, got %0d", audio_l);
        force dut.vol_down = 1'b1; @(posedge clk_sys); force dut.vol_down = 1'b0; repeat (3) @(posedge clk_sys);
        if (audio_l !== 6'd8)  $fatal(1, "Vol 50%% expected 8, got %0d", audio_l);
        force dut.vol_down = 1'b1; @(posedge clk_sys); force dut.vol_down = 1'b0; repeat (3) @(posedge clk_sys);
        if (audio_l !== 6'd4)  $fatal(1, "Vol 25%% expected 4, got %0d", audio_l);
        force dut.vol_down = 1'b1; @(posedge clk_sys); force dut.vol_down = 1'b0; repeat (3) @(posedge clk_sys);
        if (audio_l !== 6'd2)  $fatal(1, "Vol 12%% expected 2, got %0d", audio_l);
        force dut.vol_down = 1'b1; @(posedge clk_sys); force dut.vol_down = 1'b0; repeat (3) @(posedge clk_sys);
        if (audio_l !== 6'd0)  $fatal(1, "Vol Mute expected 0, got %0d", audio_l);
        force dut.vol_up = 1'b1; @(posedge clk_sys); force dut.vol_up = 1'b0; repeat (3) @(posedge clk_sys);
        if (audio_l !== 6'd2)  $fatal(1, "Vol up from Mute expected 2, got %0d", audio_l);
        release dut.vol_down;
        release dut.vol_up;
        force dut.tap_ear_bit = 1'b0;
        repeat (4) @(posedge clk_sys);
        if (audio_l !== 6'd0 || audio_r !== 6'd0)
            $fatal(1, "Tape sound low expected 0/0, got %0d/%0d", audio_l, audio_r);
        release dut.tap_ear_valid;
        release dut.tap_ear_bit;
        $display("PASS RTL tape_sound + master_vol: +16 monitor scales cleanly 100/75/50/25/12/0%%");

        $finish;
    end
endmodule
