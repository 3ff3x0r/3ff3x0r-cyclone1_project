`timescale 1ps/1ps

module beta_top_tb;
    localparam integer SYS_PERIOD_PS = 11640;
    localparam integer SDRAM_LEAD_PS = 2909;
    localparam [21:0] GUEST_BUFFER = 22'h000100; // C100 in RAM bank 0
    localparam [21:0] FIRST_SECTOR = 22'h060000;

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

    reg boot_commit_valid = 1'b0;
    reg boot_stage_ok = 1'b0;
    reg boot_ram_init_ok = 1'b0;
    wire boot_commit_ready, boot_publish, boot_commit_done;
    wire [7:0] boot_error;
    wire mem_ready, clocks_ready, boot_overlay, cfg_valid, cpu_mem_deadline_miss;

    reg ext_ld_mem_req = 1'b0;
    reg ext_ld_mem_we = 1'b0;
    reg [21:0] ext_ld_mem_addr = 22'd0;
    reg [7:0] ext_ld_mem_wdata = 8'd0;
    wire ext_ld_mem_accept, ext_ld_mem_rvalid;
    wire [7:0] ext_ld_mem_rdata;

    wire sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n;
    wire [12:0] sdram_a;
    wire [1:0] sdram_ba, sdram_dqm;
    wire [15:0] sdram_dq;

    wire clk_cpu;
    cpu_clock_model #(.FABRIC_PERIOD_PS(SYS_PERIOD_PS)) cpu_clock (clk_cpu);
    spectrum_top #(.ROM_SLOT_BYTES(15'd64), .EPCS_SIM_MODEL(1'b1)) dut (
        .clk_sys(clk_sys), .clk_cpu(clk_cpu), .rst_n(rst_n), .clk_vga(clk_sys), .rst_vga_n(rst_n),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n),
        .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n), .sdram_a(sdram_a),
        .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm), .sdram_dq(sdram_dq),
        .vga_r(), .vga_g(), .vga_b(), .vga_hs_n(), .vga_vs_n(), .vga_blank(),
        .ps2_clk(1'b1), .ps2_data(1'b1), .joy1_n(6'h3f), .joy2_n(6'h3f),
        .audio_l(), .audio_r(), .sd_cs_n(), .sd_sck(), .sd_mosi(), .sd_miso(1'b1),
        .esp_txd(1'b1), .esp_rxd(),
        .pending_profile_id(4'd8), .pending_ram_size_id(2'd2),
        .pending_timing_id(3'd5), .pending_paging_id(3'd4),
        .pending_rom_set_id(16'd1), .pending_rom_valid_mask(4'b0111),
        .pending_psg_enable(1'b1), .pending_disk_kind(2'd2),
        .pending_input_map_id(2'd1), .pending_joy1_b_map(2'd0), .pending_joy2_b_map(2'd0),
        .pending_tap_mounted(1'b0), .pending_tap_base(22'd0), .pending_tap_length(32'd0),
        .boot_commit_valid(boot_commit_valid), .boot_commit_ready(boot_commit_ready),
        .boot_stage_ok(boot_stage_ok), .boot_ram_init_ok(boot_ram_init_ok),
        .boot_publish(boot_publish), .boot_commit_done(boot_commit_done), .boot_error(boot_error),
        .boot_recovery(), .loader_diag_active(1'b0), .loader_diag_code(8'd0),
        .ext_ld_mem_req(ext_ld_mem_req), .ext_ld_mem_accept(ext_ld_mem_accept),
        .ext_ld_mem_addr(ext_ld_mem_addr), .ext_ld_mem_we(ext_ld_mem_we),
        .ext_ld_mem_wdata(ext_ld_mem_wdata), .ext_ld_mem_rvalid(ext_ld_mem_rvalid),
        .ext_ld_mem_rdata(ext_ld_mem_rdata), .mem_ready(mem_ready), .clocks_ready(clocks_ready),
        .boot_overlay(boot_overlay), .cfg_valid(cfg_valid),
        .cpu_mem_deadline_miss(cpu_mem_deadline_miss)
    );

    // The controller's 22-bit byte address always leaves U5 A10..A12 of
    // the row at zero. Model the lower 4 MiB with the same column and BA wiring.
    sdram_x16_model #(.ROW_BITS(10)) sdram (
        .rst_n(rst_n), .clk(sdram_clk), .cke(sdram_cke), .cs_n(sdram_cs_n),
        .ras_n(sdram_ras_n), .cas_n(sdram_cas_n), .we_n(sdram_we_n), .a(sdram_a),
        .ba(sdram_ba), .dqm(sdram_dqm), .dq(sdram_dq), .column_word_addr()
    );

    task loader_request;
        input [21:0] address;
        input write_enable;
        input [7:0] write_data;
        begin
            @(negedge clk_sys);
            ext_ld_mem_addr = address;
            ext_ld_mem_we = write_enable;
            ext_ld_mem_wdata = write_data;
            ext_ld_mem_req = 1'b1;
            @(posedge clk_sys);
            while (ext_ld_mem_accept !== 1'b1)
                @(posedge clk_sys);
            @(negedge clk_sys);
            ext_ld_mem_req = 1'b0;
            ext_ld_mem_we = 1'b0;
        end
    endtask

    task check_loader_read;
        input [21:0] address;
        input [7:0] expected;
        begin
            loader_request(address, 1'b0, 8'd0);
            @(posedge clk_sys);
            while (ext_ld_mem_rvalid !== 1'b1)
                @(posedge clk_sys);
            if (ext_ld_mem_rdata !== expected) begin
                $display("SDRAM byte %06h expected %02h, read %02h", address, expected, ext_ld_mem_rdata);
                $fatal(1, "RAM readback mismatch");
            end
        end
    endtask

    // Original test program, in execution order. Promotion copies 64 bytes
    // per slot. Only the JP at the high TR-DOS entry needs a direct preload.
    localparam [511:0] SLOT0 = {
        8'hf3,         // DI
        24'h01fd7f,    // LD BC,7FFD
        16'h3e10,      // LD A,10
        16'hed79,      // OUT (C),A selects 48 BASIC
        448'd0
    };
    localparam [511:0] SLOT1 = {
        64'd0,         // continue at PC 0008
        24'hc3003d,    // JP 3D00 pages in the Beta ROM
        424'd0
    };
    localparam [511:0] SLOT2 = {
        32'h3e1cd3ff,  // LD A,1C / OUT (FF),A  drive A, side zero
        32'h3e01d35f,  // LD A,01 / OUT (5F),A  sector 1
        32'h3e80d31f,  // LD A,80 / OUT (1F),A  read sector
        24'h2100c1,    // LD HL,C100
        24'h017f00,    // LD BC,007F
        16'hdbff,      // poll at 0012: IN A,(FF)
        16'he6c0,      // AND C0
        16'h28fa,      // JR Z,poll
        24'hfa1f00,    // JP M,001F when INTRQ
        16'heda2,      // INI transfers one DRQ byte to (HL)
        16'h18f3,      // JR poll
        16'hdb1f,      // IN A,(1F) acknowledges INTRQ
        24'h3200c2,    // LD (C200),A saves final status
        8'h76,         // HALT
        216'd0
    };

    integer reads = 0, writes = 0;
    reg finished = 0;
    always @(posedge clk_sys) begin
        if (rst_n && cpu_mem_deadline_miss !== 1'b0)
            $fatal(1, "CPU memory deadline missed");
        if (rst_n && boot_error !== 0)
            $fatal(1, "Boot error %h", boot_error);
        if (rst_n && dut.disk_rd_req && dut.disk_rd_accept) begin
            if (reads >= 256 || dut.ld_mem_we || dut.ld_mem_addr !== FIRST_SECTOR + reads)
                $fatal(1, "Unexpected disk access %h at offset %d", dut.ld_mem_addr, reads);
            reads <= reads + 1;
        end
        if (rst_n && !boot_overlay && dut.core_mem_req && dut.core_mem_accept && dut.core_mem_we) begin
            if (dut.core_mem_addr !== GUEST_BUFFER + writes || writes > 256)
                $fatal(1, "Unexpected guest write at %h", dut.core_mem_addr);
            if (writes == 256)
                finished <= 1;
            writes <= writes + 1;
        end
    end

    integer i;
    initial begin
        repeat (3) @(negedge clk_sys);
        rst_n = 1;
        wait (mem_ready && clocks_ready && boot_commit_ready);
        for (i = 0; i < 64; i = i + 1) begin
            loader_request(22'h030000 + i, 1, SLOT0[511-i*8 -: 8]);
            loader_request(22'h034000 + i, 1, SLOT1[511-i*8 -: 8]);
            loader_request(22'h038000 + i, 1, SLOT2[511-i*8 -: 8]);
        end
        // Slot 2, 3D00: JP 0000 within the newly paged ROM.
        loader_request(22'h02bd00, 1, 8'hc3);
        loader_request(22'h02bd01, 1, 8'h00);
        loader_request(22'h02bd02, 1, 8'h00);
        for (i = 0; i < 256; i = i + 1)
            loader_request(FIRST_SECTOR + i, 1, i[7:0] ^ 8'h8f);
        wait (dut.mem_idle);
        @(negedge clk_sys);
        boot_stage_ok = 1;
        boot_ram_init_ok = 1;
        boot_commit_valid = 1;
        @(posedge clk_sys);
        while (!boot_commit_ready) @(posedge clk_sys);
        @(negedge clk_sys);
        boot_commit_valid = 0;
        wait (boot_commit_done);
        wait (finished);
        if (reads != 256)
            $fatal(1, "Expected 256 disk fetches, got %d", reads);
        for (i = 0; i < 256; i = i + 1)
            check_loader_read(GUEST_BUFFER + i, i[7:0] ^ 8'h8f);
        check_loader_read(GUEST_BUFFER + 256, 0);
        $display("PASS Pentagon T80 Beta Disk: ROM paging, 256 sector bytes in RAM and zero status");
        $finish;
    end

    initial begin
        #(64'd1700000 * SYS_PERIOD_PS);
        $fatal(1, "Timeout after %d disk fetches and %d guest writes", reads, writes);
    end
endmodule
