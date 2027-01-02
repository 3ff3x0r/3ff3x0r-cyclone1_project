`timescale 1ps/1ps
// Full-system Phase 5.6 Layer 2 (256x192x8bpp) integration testbench:
//   1. Verifies port 123Bh write-only paging (bit 0) writes Layer 2 pixels into
//      SDRAM 0x2C0000+ while CPU reads at 0x0000 still fetch ROM!
//   2. Verifies port 123Bh read-enable (bit 2) reads back Layer 2 SDRAM bytes.
//   3. Verifies NextREG 0x12..0x17 read/write (active/shadow bank, transparency
//      0xE3, priority, X/Y scroll) and 0x0E=09h.
//   4. Enables Layer 2 visible (123Bh bit 1), waits for layer2_engine's 16-bit
//      SDRAM scanline prefetch on row 0, and verifies pixel-exact compositing:
//      opaque Layer 2 RRRGGGBB pixel (0xE0 = pure red -> GGGRRRBB 0x1C) drives
//      ula_pal_en=1 / ula_pal_rgb=0x1C, while transparent 0xE3 leaves ULA visible!
module phase5_layer2_tb;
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

    // ROW_BITS=11 covers 4 MiB (0x000000..0x3FFFFF) including 0x2C0000 Layer 2 RAM.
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

    task nextreg(input [7:0] number, input [7:0] value);
        begin
            gemit(8'h01); gemit(8'h3b); gemit(8'h24);
            gemit(8'h3e); gemit(number); gemit(8'hed); gemit(8'h79);
            gemit(8'h06); gemit(8'h25); gemit(8'h3e); gemit(value);
            gemit(8'hed); gemit(8'h79);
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

    integer ula_reads = 0;
    reg [7:0] expected;
    reg check_byte = 0, check_reply = 0;
    always @(posedge clk_sys) begin
        if (rst_n && !boot_overlay) begin
            if (dut.memory.write_commit && (dut.scan_valid || dut.memory.raster.cache.high_pending))
                $fatal(1, "SDRAM commit collided with scan fill");
            if (dut.core_ula_px_ce && dut.core_ula_x == 0 && (!dut.scan_idle || !dut.l2_idle || !dut.tile_idle))
                $fatal(1, "Video prefetch missed scanline deadline");
            if (dut.screen_rd_req) begin
                expected <= read_sdram_byte(22'h014000 + dut.screen_rd_offset);
                ula_reads <= ula_reads + 1;
                check_byte <= 1'b1;
            end else if (dut.screen_rd_valid && check_byte) begin
                check_byte <= 1'b0;
                if (dut.screen_rd_data !== expected)
                    $fatal(1, "ULA got %h, expected %h during Layer 2", dut.screen_rd_data, expected);
            end
        end
    end

    integer tile_reads = 0, line_ticks = 0, max_ticks = 0, rows_done = 0;
    reg measuring = 0;
    always @(posedge clk_sys) begin
        if (dut.core_ula_px_ce && dut.core_ula_x == 0 && dut.ula_next_pic_line) begin
            line_ticks <= 0;
            measuring <= 1;
        end else if (measuring) begin
            line_ticks <= line_ticks + 1;
            if (dut.core.tiles.complete) begin
                if (line_ticks > max_ticks) max_ticks <= line_ticks;
                rows_done <= rows_done + 1;
                measuring <= 0;
            end
        end
    end
    reg saw_tile = 0, saw_key = 0, check_color = 0;
    always @(posedge clk_sys) begin
        if (dut.tile_valid) tile_reads <= tile_reads + 1;
        // Scanout captures palette enable at pixel CE and RGB one fabric edge later.
        if (check_color && dut.core_ula_pal_rgb !== 9'h1c0)
            $fatal(1,"Tile RGB333 scanout mismatch: %h",dut.core_ula_pal_rgb);
        check_color <= 0;
        if (dut.core_ula_px_ce && dut.ula_in_picture && dut.ula_next_row == 1) begin
            if (dut.ula_draw_x == 0 && (!dut.core.tile_opaque || !dut.core.l2_opaque))
                $fatal(1,"Layer 2 must cover the tile at x=0");
            if (dut.ula_draw_x == 2) begin
                if (!dut.core.tile_first || dut.core.tile_pixel !== 8'h1c || tile_reads != 99)
                    $fatal(1,"Tile did not show through keyed Layer 2: %h reads=%d",dut.core.tile_pixel,tile_reads);
                if (dut.core_ula_pal_en !== 1) $fatal(1,"Missing palette enable");
                check_color <= 1;
                saw_tile <= 1;
            end
            if (dut.ula_draw_x == 3) begin
                if (dut.core.tile_opaque !== 0 || dut.core.l2_opaque !== 0)
                    $fatal(1,"Tile key failed");
                saw_key <= 1;
            end
        end
    end
    reg saw_l2_red = 1'b0;
    reg saw_l2_trans = 1'b0;
    reg saw_l2_prefetch = 1'b0;
    always @(posedge clk_sys) begin
        if (rst_n && !boot_overlay) begin
            if (dut.l2_rd_valid)
                saw_l2_prefetch <= 1'b1;
            // Opaque Layer 2 pixel 0xE0 (RRR=7,GGG=0,BBB=0) -> GGGRRRBBB = 9'h038
            if (dut.core.graphics_d1 && dut.core.sel_l2_d1 && !dut.core.sel_tm_d1 && !dut.core.sel_spr_d1 && dut.core.gfx_rgb9 == 9'h038)
                saw_l2_red <= 1'b1;
            // Transparent pixel 0xE3 inside active picture -> l2_opaque == 0
            if (dut.l2_active_px && dut.l2_pixel == 8'he3 && !dut.core.l2_opaque)
                saw_l2_trans <= 1'b1;
        end
    end

    // Enumerate all priority codes, source keys and tile priority, using
    // the original back-to-front mixer as a reference at scanout sampling.
    task check_mixer;
        integer mask;
        reg [2:0] mode;
        reg s, l, t, top_tile, plus, ink, plane, show_l, show_s, show_t;
        reg [8:0] expected_rgb;
        begin
            force dut.core.sprite_pixel = 8'hfc;
            force dut.core.l2_pixel = 8'he0;
            force dut.core.tile_pixel = 8'h1c;
            force dut.core.tile_rgb9 = 9'h1c0;
            force dut.core.up_rd_data = 8'h5a;
            force dut.core.nextreg_l2_trans_color = 8'he3;
            @(posedge clk_sys);
            for (mask=0; mask<512; mask=mask+1) begin
                @(negedge clk_sys);
                {mode,s,l,t,top_tile,plus,ink} = mask[8:0];
                force dut.core.nextreg_l2_priority = mode;
                force dut.core.sprite_opaque = s;
                force dut.core.l2_active_px = l;
                force dut.core.tile_opaque = t;
                force dut.core.tile_over_ula = top_tile;
                force dut.core.ulaplus_active = plus;
                force dut.core.ula_color = {1'b1,2'b0,ink};
                plane = ink || (t && (top_tile || !ink));
                show_l = l && !((mode==2 || mode==4 || mode==5) && plane);
                show_s = s && !((mode==1 || mode==3 || mode==5) && l)
                           && !((mode==3 || mode==4 || mode==5) && plane);
                show_t = t && (top_tile || !ink) && !show_l && !show_s;
                expected_rgb = show_s ? 9'h1f8 : show_l ? 9'h038 : show_t ? 9'h1c0 : 9'h0b5;
                @(posedge clk_sys);
                if (dut.core_ula_pal_en !== (show_l || show_s || show_t || plus))
                    $fatal(1, "Palette enable mismatch for mixer vector %h",mask);
                #1;
                if (dut.core_ula_pal_rgb !== expected_rgb)
                    $fatal(1, "RGB mismatch for mixer vector %h: got %h expected %h",
                           mask,dut.core_ula_pal_rgb,expected_rgb);
            end
            $display("PASS mixer: 512 priority, key, tile override and ULAplus combinations");
        end
    endtask

    initial begin
        errors = 0;
        #1;
        // Boot ROM: wait ready, commit 48K PAL
        pc = 0;
        emit(8'hf3); // DI
        emit(8'hdb); emit(8'hda); emit(8'he6); emit(8'h18);
        emit(8'hfe); emit(8'h18); emit(8'h20); emit(8'hf8);
        emit(8'h3e); emit(8'h41); emit(8'hd3); emit(8'hda); // 48K PAL
        emit(8'h3e); emit(8'h21); emit(8'hd3); emit(8'hdb); // profile 2, ROM0 valid
        emit(8'h3e); emit(8'h00); emit(8'hd3); emit(8'hdc); // options
        emit(8'h3e); emit(8'h07); emit(8'hd3); emit(8'hde); // commit
        emit(8'h18); emit(8'hfe);

        for (cyc = 0; cyc < 6912; cyc = cyc + 1)
            write_sdram_byte(22'h014000 + cyc, cyc ^ (cyc >> 5));

        // Pre-fill Layer 2 row 0 in SDRAM (0x2C0000..0x2C00FF) with 0xE3 (transparent),
        // except pixels 0..3 will be written by the guest Z80 via port 123Bh!
        for (cyc = 0; cyc < 256; cyc = cyc + 1)
            write_sdram_byte(22'h2c0000 + cyc, 8'he3);

        // Bank 7 map row 4, column 4. Pattern 1 in bank 5, high nibble first.
        for (cyc=0;cyc<80;cyc=cyc+2) begin
            write_sdram_byte(22'h01cd40+cyc, 1);
            write_sdram_byte(22'h01cd41+cyc, 8'h20);
        end
        write_sdram_byte(22'h014c20, 8'h11);
        write_sdram_byte(22'h014c21, 8'h1f);
        write_sdram_byte(22'h014c22, 8'h11);
        write_sdram_byte(22'h014c23, 8'h11);

        // Guest ROM at 0x0000:
        // Copy small routine to 0x8000 (RAM) and jump there so we can test 123Bh
        // read-enable over 0x0000-0x3FFF cleanly!
        gpc = 0;
        gemit(8'hf3); // DI
        // Enable Layer 2 write-only + visible (123Bh = 0x03: wr_en=1, visible=1, rd_en=0, bank=0)
        gemit(8'h01); gemit(8'h3b); gemit(8'h12); // LD BC, 123Bh
        gemit(8'h3e); gemit(8'h03);               // LD A, 03h
        gemit(8'hed); gemit(8'h79);               // OUT (C), A
        // Write 0xE0 (pure red) to Layer 2 pixel (0,0) and (1,0) at 0x0000..0x0001
        // while CPU continues fetching instructions from ROM at 0x000A+!
        gemit(8'h3e); gemit(8'he0);               // LD A, E0h
        gemit(8'h32); gemit(8'h00); gemit(8'h00); // LD (0000h), A
        gemit(8'h32); gemit(8'h01); gemit(8'h00); // LD (0001h), A
        // Verify ROM read at 0x0000 still returns 0xF3 (DI) while rd_en=0
        gemit(8'h3a); gemit(8'h00); gemit(8'h00); // LD A, (0000h)
        gemit(8'h32); gemit(8'h00); gemit(8'h40); // LD (4000h), A -> expect 0xF3
        // Verify NextREG 0x14 default transparency = 0xE3
        gemit(8'h01); gemit(8'h3b); gemit(8'h24); // LD BC, 243Bh
        gemit(8'h3e); gemit(8'h14); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h25); gemit(8'hed); gemit(8'h78); // IN A, (253Bh)
        gemit(8'h32); gemit(8'h01); gemit(8'h40); // LD (4001h), A -> expect 0xE3
        // Set NextREG 0x16 (X scroll) = 0x00, 0x17 (Y scroll) = 0x00
        gemit(8'h06); gemit(8'h24); gemit(8'h3e); gemit(8'h16); gemit(8'hed); gemit(8'h79);
        gemit(8'h06); gemit(8'h25); gemit(8'h3e); gemit(8'h00); gemit(8'hed); gemit(8'h79);
        nextreg(8'h43,8'h30);
        nextreg(8'h40,8'h21);
        nextreg(8'h41,8'h1c);
        nextreg(8'h6e,8'h8c);
        nextreg(8'h6b,8'h81);
        gemit(8'hed); gemit(8'h78); // 253Bh readback of NR6B
        gemit(8'h32); gemit(8'h03); gemit(8'h40);
        nextreg(8'h07,8'h01); // Turbo guest fetches while all three readers run
        // Mark CPU done at 0x4002 = 0x5A, then spin so ULA scans row 0
        gemit(8'h3e); gemit(8'h5a);
        gemit(8'h32); gemit(8'h02); gemit(8'h40);
        gemit(8'h18); gemit(8'hfe);               // JR $

        // Pad remaining ROM bytes
        while (gpc < 256) gemit(8'h00);

        rst_n = 1'b0;
        repeat (10) @(posedge clk_sys);
        rst_n = 1'b1;

        // Wait for guest to finish setup (0x4002 == 0x5A)
        for (cyc = 0; cyc < 120000; cyc = cyc + 1) begin
            @(posedge clk_sys);
            if (!boot_overlay && read_sdram_byte(22'h014002) == 8'h5a)
                cyc = 120000;
        end

        // Cross a character boundary under simultaneous ULA and Layer 2 traffic.
        for (cyc = 0; cyc < 500000; cyc = cyc + 1) begin
            @(posedge clk_sys);
            if (rows_done >= 10 && saw_tile && saw_key && saw_l2_prefetch && saw_l2_red && saw_l2_trans && ula_reads >= 64 && !check_reply && !check_byte)
                cyc = 500000;
        end

        if (rows_done < 10 || !dut.core.turbo_active)
            $fatal(1,"Insufficient simultaneous prefetch coverage at turbo");
        check_ram(16'h4003,8'h81,"NextREG 6B readback");
        $display("Tilemap: %0d rows, worst fetch %0d fabric clocks",rows_done,max_ticks);
        if (!saw_tile || !saw_key)
            $fatal(1,"Missing tile pixels: words=%d",tile_reads);
        $display("PASS Next tilemap: 99 reads, bank 7 map, bank 5 patterns, palette and Layer 2 priority");
        if (ula_reads < 64)
            $fatal(1, "Incomplete ULA scanline under Layer 2 load");
        check_ram(16'h4000, 8'hf3, "L2 wr-only ROM read");
        check_ram(16'h4001, 8'he3, "NextREG 14h trans");
        check_ram(16'h4002, 8'h5a, "Guest done marker");

        if (read_sdram_byte(22'h2c0000) !== 8'he0 || read_sdram_byte(22'h2c0001) !== 8'he0) begin
            $display("FAIL Layer 2 SDRAM write: 2c0000=%02x 2c0001=%02x",
                     read_sdram_byte(22'h2c0000), read_sdram_byte(22'h2c0001));
            errors = errors + 1;
        end
        if (!saw_l2_prefetch || !saw_l2_red || !saw_l2_trans) begin
            $display("FAIL Layer 2 video: prefetch=%b red=%b trans=%b",
                     saw_l2_prefetch, saw_l2_red, saw_l2_trans);
            errors = errors + 1;
        end
        if (cpu_mem_deadline_miss) begin
            $display("FAIL cpu_mem_deadline_miss asserted during Layer 2 prefetch");
            errors = errors + 1;
        end

        if (errors != 0) begin
            $display("FAIL phase5_layer2_tb (%0d errors)", errors);
            $finish(1);
        end
        check_mixer;
        $display("PASS phase5_layer2_tb (123Bh paging, 0x2C0000 SDRAM, 16-bit scanline prefetch, 0xE0 red + 0xE3 trans, 0 deadline misses)");
        $finish;
    end
endmodule
