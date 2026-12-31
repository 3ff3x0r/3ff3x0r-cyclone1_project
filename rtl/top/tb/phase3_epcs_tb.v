`timescale 1ps/1ps

// Verifies Phase 3 Step A EPCS4 ASMI bridge (port F1h) wired into spectrum_top
// with real T80pa + SDRAM:
//  1. Reset and idle boot state park sim_oe_n=1, sim_sce_n=1, sim_dclk=0, sim_sdo=1.
//  2. Boot-overlay Z80 OUT (F1h) / IN (F1h) controls sim_oe_n/sim_sce_n/sim_dclk/sim_sdo
//     and reads back synchronized sim_data0 (both 0 and 1).
//  3. Dropping boot_overlay on commit immediately (combinationally) parks
//     sim_oe_n=1, sim_sce_n=1, sim_dclk=0, sim_sdo=1 even if OE_EN was left asserted.
//  4. Guest-mode Z80 OUT (F1h) / IN (F1h) is isolated: ASMI remains parked and
//     IN (F1h) reads 0xFF.
module phase3_epcs_tb;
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
    wire mem_ready, clocks_ready, boot_overlay, cfg_valid, cpu_mem_deadline_miss;
    wire [7:0] boot_error;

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
        .audio_l(), .audio_r(),
        .sd_cs_n(), .sd_sck(), .sd_mosi(), .sd_miso(1'b1),
        .esp_txd(1'b1), .esp_rxd(),
        .pending_profile_id(4'd0), .pending_ram_size_id(2'd0), .pending_timing_id(3'd0),
        .pending_paging_id(3'd0), .pending_rom_set_id(16'd0), .pending_rom_valid_mask(4'd0),
        .pending_psg_enable(1'b0), .pending_disk_kind(2'd0), .pending_input_map_id(2'd0),
        .pending_joy1_b_map(2'd0), .pending_joy2_b_map(2'd0),
        .pending_tap_mounted(1'b0), .pending_tap_base(22'd0), .pending_tap_length(32'd0),
        .boot_commit_valid(1'b0), .boot_commit_ready(), .boot_stage_ok(1'b0),
        .boot_ram_init_ok(1'b0), .boot_publish(), .boot_commit_done(), .boot_error(boot_error),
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

    reg seen_phase1 = 1'b0;
    reg seen_phase2 = 1'b0;
    reg seen_publish_active = 1'b0;
    reg seen_drop_park = 1'b0;

    // Immediately check combinational park when boot_overlay drops 1 -> 0
    always @(negedge boot_overlay) begin
        if (rst_n) begin
            #1;
            if (dut.epcs_sim_oe_n !== 1'b1 || dut.epcs_sim_sce_n !== 1'b1 ||
                dut.epcs_sim_dclk !== 1'b0 || dut.epcs_sim_sdo !== 1'b1)
                $fatal(1, "EPCS ASMI did not immediately park on boot_overlay drop: oe=%b sce=%b dclk=%b sdo=%b",
                       dut.epcs_sim_oe_n, dut.epcs_sim_sce_n, dut.epcs_sim_dclk, dut.epcs_sim_sdo);
            seen_drop_park <= 1'b1;
        end
    end

    always @(posedge clk_sys) begin
        if (rst_n) begin
            if (cpu_mem_deadline_miss !== 1'b0 || boot_error !== 8'd0)
                $fatal(1, "Unexpected deadline miss %b or boot_error %h",
                       cpu_mem_deadline_miss, boot_error);

            if (boot_overlay) begin
                if (dut.epcs_sim_oe_n === 1'b0 && dut.epcs_sim_sce_n === 1'b0 &&
                    dut.epcs_sim_dclk === 1'b0 && dut.epcs_sim_sdo === 1'b1) begin
                    seen_phase1 <= 1'b1;
                end
                if (dut.epcs_sim_oe_n === 1'b0 && dut.epcs_sim_sce_n === 1'b0 &&
                    dut.epcs_sim_dclk === 1'b1 && dut.epcs_sim_sdo === 1'b0) begin
                    seen_phase2 <= 1'b1;
                    // Flip DATA0 high once DCLK rises so second IN (F1h) observes 1
                    force dut.epcs_sim_data0 = 1'b1;
                end
                if (dut.boot_publish) begin
                    if (dut.epcs_sim_oe_n !== 1'b0 || dut.epcs_sim_sce_n !== 1'b0)
                        $fatal(1, "Expected ASMI active right before boot_overlay drop");
                    seen_publish_active <= 1'b1;
                end
            end else begin
                // Guest mode must keep ASMI parked on every cycle
                if (dut.epcs_sim_oe_n !== 1'b1 || dut.epcs_sim_sce_n !== 1'b1 ||
                    dut.epcs_sim_dclk !== 1'b0 || dut.epcs_sim_sdo !== 1'b1)
                    $fatal(1, "EPCS ASMI escaped park in guest mode: oe=%b sce=%b dclk=%b sdo=%b",
                           dut.epcs_sim_oe_n, dut.epcs_sim_sce_n, dut.epcs_sim_dclk, dut.epcs_sim_sdo);
            end
        end
    end

    integer i;
    initial begin
        // 1. Preload tiny boot ROM at 0x0000:
        //    - Wait for mem_ready + clocks_ready + boot_commit_ready (DAh & 38h == 38h)
        //    - OUT (F1h), 09h (OE_EN=1, nCSO=0, DCLK=0, ASDO=1) -> IN (F1h) -> (4000h)
        //    - OUT (F1h), 0Ah (OE_EN=1, nCSO=0, DCLK=1, ASDO=0) -> IN (F1h) -> (4001h)
        //    - Leave ASMI enabled while committing 48K PAL to verify drop-park!
        dut.boot_adapter.boot_rom[0]  = 8'hdb; dut.boot_adapter.boot_rom[1]  = 8'hda;
        dut.boot_adapter.boot_rom[2]  = 8'he6; dut.boot_adapter.boot_rom[3]  = 8'h38;
        dut.boot_adapter.boot_rom[4]  = 8'hfe; dut.boot_adapter.boot_rom[5]  = 8'h38;
        dut.boot_adapter.boot_rom[6]  = 8'h20; dut.boot_adapter.boot_rom[7]  = 8'hf8;
        dut.boot_adapter.boot_rom[8]  = 8'h3e; dut.boot_adapter.boot_rom[9]  = 8'h09;
        dut.boot_adapter.boot_rom[10] = 8'hd3; dut.boot_adapter.boot_rom[11] = 8'hf1;
        dut.boot_adapter.boot_rom[12] = 8'hdb; dut.boot_adapter.boot_rom[13] = 8'hf1;
        dut.boot_adapter.boot_rom[14] = 8'h32; dut.boot_adapter.boot_rom[15] = 8'h00; dut.boot_adapter.boot_rom[16] = 8'h40;
        dut.boot_adapter.boot_rom[17] = 8'h3e; dut.boot_adapter.boot_rom[18] = 8'h0a;
        dut.boot_adapter.boot_rom[19] = 8'hd3; dut.boot_adapter.boot_rom[20] = 8'hf1;
        dut.boot_adapter.boot_rom[21] = 8'hdb; dut.boot_adapter.boot_rom[22] = 8'hf1;
        dut.boot_adapter.boot_rom[23] = 8'h32; dut.boot_adapter.boot_rom[24] = 8'h01; dut.boot_adapter.boot_rom[25] = 8'h40;
        dut.boot_adapter.boot_rom[26] = 8'h3e; dut.boot_adapter.boot_rom[27] = 8'h41;
        dut.boot_adapter.boot_rom[28] = 8'hd3; dut.boot_adapter.boot_rom[29] = 8'hda;
        dut.boot_adapter.boot_rom[30] = 8'h3e; dut.boot_adapter.boot_rom[31] = 8'h21;
        dut.boot_adapter.boot_rom[32] = 8'hd3; dut.boot_adapter.boot_rom[33] = 8'hdb;
        dut.boot_adapter.boot_rom[34] = 8'h3e; dut.boot_adapter.boot_rom[35] = 8'h07;
        dut.boot_adapter.boot_rom[36] = 8'hd3; dut.boot_adapter.boot_rom[37] = 8'hde;
        dut.boot_adapter.boot_rom[38] = 8'h18; dut.boot_adapter.boot_rom[39] = 8'hfe;

        // 2. Preload guest ROM at staging 0x030000:
        //    Attempts OUT (F1h), 0Bh and IN A, (F1h), writes result to 8100h and 5Ah to 8101h.
        for (i = 0; i < 64; i = i + 1)
            write_sdram_byte(22'h030000 + i[21:0], 8'h00);
        write_sdram_byte(22'h030000, 8'hf3); // DI
        write_sdram_byte(22'h030001, 8'h3e); write_sdram_byte(22'h030002, 8'h0b); // LD A, 0Bh
        write_sdram_byte(22'h030003, 8'hd3); write_sdram_byte(22'h030004, 8'hf1); // OUT (F1h), A
        write_sdram_byte(22'h030005, 8'hdb); write_sdram_byte(22'h030006, 8'hf1); // IN A, (F1h)
        write_sdram_byte(22'h030007, 8'h32); write_sdram_byte(22'h030008, 8'h00); write_sdram_byte(22'h030009, 8'h81);
        write_sdram_byte(22'h03000a, 8'h3e); write_sdram_byte(22'h03000b, 8'h5a);
        write_sdram_byte(22'h03000c, 8'h32); write_sdram_byte(22'h03000d, 8'h01); write_sdram_byte(22'h03000e, 8'h81);
        write_sdram_byte(22'h03000f, 8'h76); // HALT
        write_sdram_byte(22'h008100, 8'h00);
        write_sdram_byte(22'h008101, 8'h00);
        write_sdram_byte(22'h014000, 8'h00);
        write_sdram_byte(22'h014001, 8'h00);

        // Drive DATA0 = 0 for the first boot IN (F1h) read
        force dut.epcs_sim_data0 = 1'b0;

        #200000;
        if (dut.epcs_sim_oe_n !== 1'b1 || dut.epcs_sim_sce_n !== 1'b1 ||
            dut.epcs_sim_dclk !== 1'b0 || dut.epcs_sim_sdo !== 1'b1)
            $fatal(1, "EPCS ASMI not parked during reset");
        rst_n = 1'b1;

        // Wait for boot commit and guest release
        for (i = 0; i < 400000 && (boot_overlay || !cfg_valid); i = i + 1)
            @(posedge clk_sys);
        if (boot_overlay || !cfg_valid)
            $fatal(1, "Timed out waiting for boot commit");

        // Wait for guest program to execute OUT (F1h) / IN (F1h) and write 5Ah to 008101
        for (i = 0; i < 100000 && read_sdram_byte(22'h008101) !== 8'h5a; i = i + 1)
            @(posedge clk_sys);
        if (read_sdram_byte(22'h008101) !== 8'h5a)
            $fatal(1, "Timed out waiting for guest signature");

        if (!seen_phase1 || !seen_phase2 || !seen_publish_active || !seen_drop_park)
            $fatal(1, "Missing EPCS pin checks: p1=%b p2=%b pub=%b drop=%b",
                   seen_phase1, seen_phase2, seen_publish_active, seen_drop_park);

        if (read_sdram_byte(22'h014000) !== 8'h18 || read_sdram_byte(22'h014001) !== 8'h0b)
            $fatal(1, "Boot F1h readback mismatch: got %02h %02h, expected 18 0b",
                   read_sdram_byte(22'h014000), read_sdram_byte(22'h014001));

        if (read_sdram_byte(22'h008100) !== 8'hff)
            $fatal(1, "Guest IN (F1h) expected FF, got %02h", read_sdram_byte(22'h008100));

        release dut.epcs_sim_data0;
        $display("PASS spectrum_top EPCS4 F1h: boot control/DATA0 readback (18, 0b), instant drop-park, guest isolation (ff)");
        $finish;
    end
endmodule
