`timescale 1ps/1ps

module sd_boot_tk90x_tb;
    localparam integer SYS_PERIOD_PS = 11640;
    localparam integer SDRAM_LEAD_PS = 2909;
    localparam integer ROM_BYTES = 16384;
    localparam [21:0] STAGING_BASE = 22'h030000, ACTIVE_BASE = 22'h020000,
                      BANK5_BASE = 22'h014000, SIGNATURE_ADDR = 22'h000100;
    localparam [13:0] HALT_OFFSET = 14'h000a;
    localparam [21:0] HALT_ADDR = ACTIVE_BASE + {8'd0, HALT_OFFSET};
    localparam [15:0] EXPECTED_CFG = {4'd7, 3'd4, 3'd1, 2'd1, 4'b0001};

    reg clk_sys = 1'b0;
    reg sdram_clk = 1'b0;
    reg rst_n = 1'b0;
    always #(SYS_PERIOD_PS / 2) clk_sys = !clk_sys;
    initial begin
        #(SYS_PERIOD_PS / 2 - SDRAM_LEAD_PS);
        forever begin
            sdram_clk = !sdram_clk;
            #(SYS_PERIOD_PS / 2);
        end
    end

    wire clk_cpu;
    cpu_clock_model #(.FABRIC_PERIOD_PS(SYS_PERIOD_PS)) cpu_clock (clk_cpu);

    wire sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n;
    wire [12:0] sdram_a;
    wire [1:0] sdram_ba, sdram_dqm;
    wire [15:0] sdram_dq;
    wire sd_cs_n, sd_sck, sd_mosi;
    reg sd_miso = 1'b1;
    wire vga_vs_n;
    wire boot_overlay, cfg_valid, boot_publish, boot_commit_done;
    wire cpu_mem_deadline_miss;
    wire [7:0] boot_error;

    spectrum_top #(
        .BOOT_ROM_FILE("firmware/boot_raw_tk90x.hex"),
        .BOOT_ROM_SIZE(4096),
        .USE_INTERNAL_LOADER_REGS(1'b1),
        .EPCS_SIM_MODEL(1'b1)
    ) dut (
        .clk_sys(clk_sys), .clk_cpu(clk_cpu), .rst_n(rst_n), .clk_vga(clk_sys), .rst_vga_n(rst_n),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n),
        .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n), .sdram_a(sdram_a),
        .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm), .sdram_dq(sdram_dq),
        .vga_r(), .vga_g(), .vga_b(), .vga_hs_n(), .vga_vs_n(vga_vs_n), .vga_blank(),
        .ps2_clk(1'b1), .ps2_data(1'b1), .joy1_n(6'h3f), .joy2_n(6'h3f),
        .audio_l(), .audio_r(),
        .sd_cs_n(sd_cs_n), .sd_sck(sd_sck), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .esp_txd(1'b1), .esp_rxd(),
        .pending_profile_id(4'd0), .pending_ram_size_id(2'd0),
        .pending_timing_id(3'd0), .pending_paging_id(3'd0), .pending_rom_set_id(16'd0),
        .pending_rom_valid_mask(4'd0), .pending_psg_enable(1'b0), .pending_disk_kind(2'd0),
        .pending_input_map_id(2'd0), .pending_joy1_b_map(2'd0), .pending_joy2_b_map(2'd0),
        .pending_tap_mounted(1'b0), .pending_tap_base(22'd0), .pending_tap_length(32'd0),
        .boot_commit_valid(1'b0), .boot_commit_ready(),
        .boot_stage_ok(1'b0), .boot_ram_init_ok(1'b0),
        .boot_publish(boot_publish), .boot_commit_done(boot_commit_done), .boot_error(boot_error),
        .boot_recovery(), .loader_diag_active(1'b0), .loader_diag_code(8'd0),
        .ext_ld_mem_req(1'b0), .ext_ld_mem_accept(), .ext_ld_mem_addr(22'd0),
        .ext_ld_mem_we(1'b0), .ext_ld_mem_wdata(8'd0), .ext_ld_mem_rvalid(), .ext_ld_mem_rdata(),
        .mem_ready(), .clocks_ready(), .boot_overlay(boot_overlay), .cfg_valid(cfg_valid),
        .cpu_mem_deadline_miss(cpu_mem_deadline_miss)
    );

    sdram_x16_model #(.ROW_BITS(10)) sdram (
        .rst_n(rst_n), .clk(sdram_clk), .cke(sdram_cke), .cs_n(sdram_cs_n),
        .ras_n(sdram_ras_n), .cas_n(sdram_cas_n), .we_n(sdram_we_n), .a(sdram_a),
        .ba(sdram_ba), .dqm(sdram_dqm), .dq(sdram_dq), .column_word_addr()
    );

    function [7:0] guest_rom_byte(input [13:0] offset);
        case (offset)
            14'h0000: guest_rom_byte = 8'hf3; // DI
            14'h0001: guest_rom_byte = 8'h3e; // LD A,42h
            14'h0002: guest_rom_byte = 8'h42;
            14'h0003: guest_rom_byte = 8'h32; // LD (C100h),A
            14'h0004: guest_rom_byte = 8'h00;
            14'h0005: guest_rom_byte = 8'hc1;
            14'h0006: guest_rom_byte = 8'h3c; // INC A
            14'h0007: guest_rom_byte = 8'h32; // LD (C101h),A
            14'h0008: guest_rom_byte = 8'h01;
            14'h0009: guest_rom_byte = 8'hc1;
            HALT_OFFSET: guest_rom_byte = 8'h76;
            default: guest_rom_byte = offset[7:0] ^ {2'b01, offset[13:8]};
        endcase
    endfunction

    function [15:0] crc16_byte(input [15:0] previous, input [7:0] data);
        reg [15:0] crc;
        integer bit_number;
        begin
            crc = previous;
            for (bit_number = 7; bit_number >= 0; bit_number = bit_number - 1)
                crc = (crc << 1) ^ ((crc[15] ^ data[bit_number]) ? 16'h1021 : 16'h0000);
            crc16_byte = crc;
        end
    endfunction

    // SPI-mode SDHC card. Sample MOSI on rising SCK and drive MISO on falling SCK.
    reg [47:0] command;
    reg [7:0] reply [0:517];
    reg [15:0] sector_crc;
    integer spi_bits = 0, idle_clocks = 0, sectors = 0;
    integer index, reply_bit;

    always @(negedge sd_cs_n) begin
        spi_bits = 0;
        command = 0;
        for (index = 0; index < 518; index = index + 1)
            reply[index] = 8'hff;
    end

    always @(posedge sd_sck) begin
        if (sd_cs_n) begin
            idle_clocks = idle_clocks + 1;
        end else begin
            spi_bits = spi_bits + 1;
            if (spi_bits <= 48)
                command = {command[46:0], sd_mosi};
            if (spi_bits == 48) begin
                case (command[47:40])
                    8'h40: begin // GO_IDLE_STATE
                        if (idle_clocks < 74 || command[39:0] !== 40'h0000000095)
                            $fatal(1, "Invalid SD startup clocks or CMD0");
                        reply[1] = 8'h01;
                    end
                    8'h48: {reply[1], reply[2], reply[3], reply[4], reply[5]} = 40'h01000001aa;
                    8'h77: reply[1] = 8'h01; // APP_CMD
                    8'h69: reply[1] = 8'h00; // SD_SEND_OP_COND
                    8'h7a: {reply[1], reply[2], reply[3], reply[4], reply[5]} = 40'h00c0ff8000;
                    8'h51: begin // READ_SINGLE_BLOCK
                        if (sectors >= 32 || command[39:8] !== (sectors + 32'd1))
                            $fatal(1, "Expected LBA %0d, received %0d", sectors + 1, command[39:8]);
                        reply[1] = 8'h00;
                        reply[3] = 8'hfe;
                        sector_crc = 16'd0;
                        for (index = 0; index < 512; index = index + 1) begin
                            reply[4 + index] = guest_rom_byte({sectors[4:0], index[8:0]});
                            sector_crc = crc16_byte(sector_crc, reply[4 + index]);
                        end
                        {reply[516], reply[517]} = sector_crc;
                        sectors = sectors + 1;
                    end
                    default: $fatal(1, "Unexpected SPI command %h", command[47:40]);
                endcase
            end
        end
    end

    always @(negedge sd_sck or posedge sd_cs_n) begin
        reply_bit = spi_bits - 48;
        sd_miso = !sd_cs_n && reply_bit >= 0 && reply_bit < 518 * 8
                  ? reply[reply_bit / 8][7 - reply_bit % 8] : 1'b1;
    end

    // Read the data captured by the pin-level SDRAM model after write drain.
    function [7:0] sdram_byte(input [21:0] address);
        reg [15:0] word_data;
        begin
            word_data = sdram.storage[address[21:1]];
            sdram_byte = address[0] ? word_data[15:8] : word_data[7:0];
        end
    endfunction

    time last_boot_vsync = 0;
    reg boot_vsync_checked = 1'b0;
    always @(negedge vga_vs_n) begin
        if (rst_n && boot_overlay) begin
            if (last_boot_vsync != 0) begin
                if ($time - last_boot_vsync < 64'd16600000000 ||
                    $time - last_boot_vsync > 64'd16800000000)
                    $fatal(1, "Boot VGA frame period %0t ps is outside 60 Hz tolerance",
                           $time - last_boot_vsync);
                boot_vsync_checked = 1'b1;
            end
            last_boot_vsync = $time;
        end
    end

    reg first_guest_read = 1'b0;
    reg halt_opcode_fetched = 1'b0;
    integer halt_reads = 0;
    always @(posedge clk_sys) begin
        if (rst_n) begin
            if (boot_error !== 8'd0 || cpu_mem_deadline_miss !== 1'b0)
                $fatal(1, "Boot error %h or CPU memory deadline miss %b",
                       boot_error, cpu_mem_deadline_miss);
            if (dut.regs_loader_diag_active)
                $fatal(1, "Boot firmware reported diagnostic code %h", dut.regs_loader_diag_code);
            if (dut.core_mem_req && dut.core_mem_accept && !dut.core_mem_we) begin
                if (!first_guest_read) begin
                    if (boot_overlay || !dut.guest_reset_n ||
                        dut.core.addr !== 16'h0000 || dut.core_mem_addr !== ACTIVE_BASE)
                        $fatal(1, "First guest read did not fetch from active ROM slot 0");
                    first_guest_read <= 1'b1;
                end
                if (halt_opcode_fetched) begin
                    if (dut.core_mem_addr !== HALT_ADDR + 22'd1)
                        $fatal(1, "Guest advanced past HALT to %06h", dut.core_mem_addr);
                    halt_reads <= halt_reads + 1;
                end else if (dut.core_mem_addr == HALT_ADDR) begin
                    halt_opcode_fetched <= 1'b1;
                end
            end
        end
    end

    integer byte_index;
    reg [15:0] initial_rom_word;
    initial begin
        // Seed each byte to a different value so a missing write fails even
        // in a two-state simulator that initializes the SDRAM array to zero.
        for (byte_index = 0; byte_index < ROM_BYTES; byte_index = byte_index + 2) begin
            initial_rom_word = ~{guest_rom_byte(byte_index[13:0] + 14'd1),
                                 guest_rom_byte(byte_index[13:0])};
            sdram.storage[STAGING_BASE[21:1] + byte_index[21:1]] = initial_rom_word;
            sdram.storage[ACTIVE_BASE[21:1] + byte_index[21:1]] = initial_rom_word;
            sdram.storage[BANK5_BASE[21:1] + byte_index[21:1]] = 16'h5aa5;
        end
        repeat (4) @(negedge clk_sys);
        if (boot_overlay !== 1'b1 || cfg_valid !== 1'b0 || dut.video_timing_id !== 3'd4)
            $fatal(1, "Cold reset did not select the TK90X 60 Hz boot overlay");
        rst_n = 1'b1;

        wait (dut.promo_active === 1'b1);
        @(negedge clk_sys);
        if (!boot_overlay || dut.cpu_reset_n || dut.guest_reset_n ||
            sectors != 32 || !boot_vsync_checked)
            $fatal(1, "Promotion started before SD loading, boot timing check or CPU reset");
        for (byte_index = 0; byte_index < ROM_BYTES; byte_index = byte_index + 1) begin
            if (sdram_byte(STAGING_BASE + byte_index[21:0]) !== guest_rom_byte(byte_index[13:0]))
                $fatal(1, "Staged ROM mismatch at offset %04h", byte_index);
            if (sdram_byte(BANK5_BASE + byte_index[21:0]) !== 8'd0)
                $fatal(1, "Bank 5 was not cleared at offset %04h", byte_index);
        end
        $display("SD boot staged 16384 bytes from 32 sectors and cleared Bank 5");

        wait (boot_publish === 1'b1);
        if (boot_overlay !== 1'b1 || dut.guest_reset_n !== 1'b0 || dut.cpu_reset_n !== 1'b0)
            $fatal(1, "Boot ownership or reset changed before ROM promotion completed");
        for (byte_index = 0; byte_index < ROM_BYTES; byte_index = byte_index + 1)
            if (sdram_byte(ACTIVE_BASE + byte_index[21:0]) !== guest_rom_byte(byte_index[13:0]))
                $fatal(1, "Promoted ROM mismatch at offset %04h", byte_index);
        wait (boot_commit_done === 1'b1);
        @(negedge clk_sys);
        if (boot_commit_done !== 1'b1 || boot_overlay !== 1'b0 || cfg_valid !== 1'b1 ||
            {dut.cfg_profile_id, dut.cfg_timing_id, dut.cfg_paging_id,
             dut.cfg_ram_size_id, dut.cfg_rom_valid_mask} !== EXPECTED_CFG)
            $fatal(1, "Commit did not publish the TK90X 60 Hz 48K profile");

        // The halted T80 repeats fetches at the byte following HALT.
        wait (halt_reads >= 3);
        @(negedge clk_sys);
        if (!first_guest_read || sdram_byte(SIGNATURE_ADDR) !== 8'h42 ||
            sdram_byte(SIGNATURE_ADDR + 22'd1) !== 8'h43)
            $fatal(1, "Guest did not write 42h/43h to C100h/C101h in physical Bank 0");

        $display("PASS SD boot: TK90X 60 Hz overlay, 32 SDHC sectors, Bank 5 clear, ROM promotion and guest signature");
        $finish;
    end

    initial #400000000000 $fatal(1, "SD boot watchdog: sectors=%0d overlay=%b halt_reads=%0d",
                                  sectors, boot_overlay, halt_reads);
endmodule
