`timescale 1ns/1ps

module boot_raw_tk90x_tb;
    localparam [21:0] STAGE = 22'h030000, BANK5 = 22'h014000;
    localparam [7:0] TOKEN_TIMEOUT = 8'h42, PROMOTION_FAILED = 8'h05;

    reg clk_sys;
    initial clk_sys = 0;
    always #5 clk_sys = !clk_sys;
    reg rst_n = 0, mem_ready = 0, clocks_ready = 0;
    reg omit_token = 0, reject_commit = 0, retained_error = 0;
    reg boot_overlay;
    integer tick;
    initial tick = 0;
    always @(negedge clk_sys) tick <= tick + 1;
    wire ce_cpu = tick % 16 == 8;
    wire ce_ula = tick % 8 == 0;
    wire clk_cpu;
    cpu_clock_model #(.FABRIC_PERIOD_PS(10000)) cpu_clock (clk_cpu);

    wire boot_req, boot_io, boot_we, boot_ready;
    wire [15:0] boot_addr;
    wire [7:0] boot_wdata, boot_rdata, adapter_rdata;
    wire adapter_ready;
    core_subsystem core (
        .clk_sys(clk_sys), .clk_cpu(clk_cpu), .rst_n(rst_n),
        .cpu_reset_n(rst_n && boot_overlay), .guest_reset_n(1'b0),
        .cpu_quiesce(1'b0), .cpu_quiesced(), .boot_overlay(boot_overlay),
        .cfg_valid(1'b0), .cfg_timing_id(3'd0), .cfg_paging_id(3'd0),
        .cfg_rom_valid_mask(4'd0), .cfg_psg_enable(1'b0), .cfg_disk_kind(2'd0),
        .cfg_input_map_id(2'd0), .cfg_joy1_b_map(2'd0), .cfg_joy2_b_map(2'd0),
        .ce_cpu(ce_cpu), .ce_ula(ce_ula), .ce_psg(1'b0), .psg_ce(),
        .mem_ready(mem_ready), .cpu_mem_req(), .cpu_mem_accept(1'b0),
        .cpu_mem_addr(), .cpu_mem_we(), .cpu_mem_wdata(), .cpu_mem_rvalid(1'b0),
        .cpu_mem_rdata(8'hff), .cpu_mem_deadline_miss(),
        .boot_bus_req(boot_req), .boot_bus_io(boot_io), .boot_bus_we(boot_we),
        .boot_bus_addr(boot_addr), .boot_bus_wdata(boot_wdata),
        .boot_bus_ready(boot_ready), .boot_bus_rdata(boot_rdata),
        .screen_rd_req(), .screen_rd_bank7(), .screen_rd_offset(),
        .screen_rd_valid(1'b0), .screen_rd_data(8'd0),
        .ula_px_ce(), .ula_color(), .ula_x(), .ula_y(), .ula_hs_n(), .ula_vs_n(), .ula_blank(),
        .key_matrix_n({40{1'b1}}), .joy1(6'd0), .joy2(6'd0), .ear_bit(1'b1),
        .mic_bit(), .beeper_bit(), .ay_req(), .ay_op(), .ay_wdata(), .ay_rdata(8'hff),
        .disk_req(), .disk_we(), .disk_reg(), .disk_wdata(), .disk_rdata(8'hff), .disk_motor()
    );

    wire sd_ready;
    wire [7:0] sd_rdata;
    wire mem_req, mem_we;
    wire [21:0] mem_addr;
    wire [7:0] mem_wdata;
    wire mem_accept = mem_ready && tick % 7 == 0;
    reg mem_rvalid;
    reg [7:0] mem_rdata;
    boot_bus_adapter #(.BOOT_ROM_FILE("firmware/boot_raw_tk90x.hex")) adapter (
        .clk_sys(clk_sys), .rst_n(rst_n), .boot_overlay(boot_overlay), .mem_ready(mem_ready),
        .boot_bus_req(boot_req), .boot_bus_io(boot_io), .boot_bus_we(boot_we),
        .boot_bus_addr(boot_addr), .boot_bus_wdata(boot_wdata),
        .boot_bus_ready(adapter_ready), .boot_bus_rdata(adapter_rdata),
        .sd_bridge_ready(sd_ready), .sd_bridge_rdata(sd_rdata),
        .boot_mem_req(mem_req), .boot_mem_accept(mem_accept), .boot_mem_addr(mem_addr),
        .boot_mem_we(mem_we), .boot_mem_wdata(mem_wdata),
        .boot_mem_rvalid(mem_rvalid), .boot_mem_rdata(mem_rdata)
    );

    wire block_req, block_ready, block_we, block_tx_valid, block_rx_valid;
    wire block_rx_ready, block_done, cs_n, sck, mosi;
    wire [31:0] block_lba;
    wire [7:0] block_tx_data, block_rx_data;
    wire [3:0] block_error;
    reg miso;
    boot_sd_bridge sd_bridge (
        .clk_sys(clk_sys), .rst_n(rst_n), .sd_owner_boot(boot_overlay),
        .media_quiesce(1'b0), .boot_sd_idle(),
        .boot_bus_req(boot_req), .boot_bus_io(boot_io), .boot_bus_we(boot_we),
        .boot_bus_addr(boot_addr), .boot_bus_wdata(boot_wdata),
        .boot_bus_ready(sd_ready), .boot_bus_rdata(sd_rdata),
        .sd_blk_req(block_req), .sd_blk_ready(block_ready),
        .sd_blk_lba(block_lba), .sd_blk_we(block_we),
        .sd_blk_tx_valid(block_tx_valid), .sd_blk_tx_data(block_tx_data),
        .sd_blk_rx_valid(block_rx_valid), .sd_blk_rx_ready(block_rx_ready),
        .sd_blk_rx_data(block_rx_data), .sd_blk_done(block_done), .sd_blk_error(block_error)
    );
    sd_spi_reader #(.INIT_HALF_CYCLES(16'd3), .DATA_HALF_CYCLES(16'd2),
                    .INIT_RETRIES(13'd3), .TOKEN_WAIT_BYTES(24'd9)) reader (
        .clk_sys(clk_sys), .rst_n(rst_n), .media_quiesce(1'b0), .sd_idle(),
        .sd_blk_req(block_req), .sd_blk_ready(block_ready), .sd_blk_lba(block_lba),
        .sd_blk_we(block_we), .sd_blk_tx_valid(block_tx_valid),
        .sd_blk_tx_data(block_tx_data), .sd_blk_tx_ready(),
        .sd_blk_rx_valid(block_rx_valid), .sd_blk_rx_ready(block_rx_ready),
        .sd_blk_rx_data(block_rx_data), .sd_blk_done(block_done), .sd_blk_error(block_error),
        .sd_cs_n(cs_n), .sd_sck(sck), .sd_mosi(mosi), .sd_miso(miso)
    );

    // SPI-mode SDHC fixture. The contents differ by LBA and by sector half.
    function [7:0] payload;
        input [5:0] lba;
        input [8:0] offset;
        begin payload = offset[7:0] ^ {lba, offset[8], 1'b0}; end
    endfunction

    function [15:0] crc16;
        input [15:0] previous;
        input [7:0] data;
        integer bit_index;
        begin
            crc16 = previous ^ {data, 8'h00};
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1)
                crc16 = (crc16 << 1) ^ (crc16[15] ? 16'h1021 : 16'h0000);
        end
    endfunction

    reg [47:0] spi_command;
    reg [7:0] spi_reply [0:517];
    reg [15:0] sector_crc;
    integer spi_bits, offset, cmd17_count, high_clocks;

    // Capture the command on rising SCK. Drive the reply on falling SCK.
    always @(posedge sck or negedge cs_n or negedge rst_n) begin
        if (!rst_n) begin
            cmd17_count = 0;
            high_clocks = 0;
            spi_bits = 0;
            spi_command = 0;
        end else if (cs_n) begin
            high_clocks = high_clocks + 1;
        end else if (!sck) begin
            spi_bits = 0;
            spi_command = 0;
            for (offset = 0; offset < 518; offset = offset + 1)
                spi_reply[offset] = 8'hff;
        end else begin
            spi_bits = spi_bits + 1;
            if (spi_bits <= 48)
                spi_command = {spi_command[46:0], mosi};
            if (spi_bits == 48) begin
                case (spi_command[47:40])
                    8'h40: begin
                        if (spi_command[39:0] !== 40'h0000000095 || high_clocks < 74)
                            $fatal(1, "Invalid card startup clocks or CMD0");
                        spi_reply[1] = 8'h01;
                    end
                    8'h48: {spi_reply[1], spi_reply[2], spi_reply[3], spi_reply[4],
                            spi_reply[5]} = 40'h01000001aa;
                    8'h77: spi_reply[1] = 8'h01;
                    8'h69: begin
                        if (spi_command[39:8] !== 32'h40000000)
                            $fatal(1, "ACMD41 did not request SDHC support");
                        spi_reply[1] = 8'h00;
                    end
                    8'h7a: {spi_reply[1], spi_reply[2], spi_reply[3], spi_reply[4],
                            spi_reply[5]} = 40'h00c0ff8000;
                    8'h51: begin
                        cmd17_count = cmd17_count + 1;
                        if (spi_command[39:8] !== cmd17_count || cmd17_count > 32)
                            $fatal(1, "CMD17 expected LBA %0d, got %0d", cmd17_count, spi_command[39:8]);
                        spi_reply[1] = 8'h00;
                        if (!omit_token) begin
                            spi_reply[3] = 8'hfe;
                            sector_crc = 0;
                            for (offset = 0; offset < 512; offset = offset + 1) begin
                                spi_reply[4 + offset] = payload(cmd17_count[5:0], offset[8:0]);
                                sector_crc = crc16(sector_crc, spi_reply[4 + offset]);
                            end
                            {spi_reply[516], spi_reply[517]} = sector_crc;
                        end
                    end
                    default: $fatal(1, "Unexpected SD command %02h (arg %08h)",
                                    spi_command[47:40], spi_command[39:8]);
                endcase
            end
        end
    end

    always @(negedge sck or posedge cs_n) begin : spi_output
        integer reply_bit;
        reply_bit = spi_bits - 48;
        miso = 1;
        if (!cs_n && reply_bit >= 0 && reply_bit < 518*8)
            miso = spi_reply[reply_bit / 8][7 - (reply_bit % 8)];
    end

    // Scratch RAM responds through the adapter. D9 accepts and posts one
    // DMA byte at a time, applying backpressure and committing one edge later.
    reg [7:0] scratch [0:40959], staging [0:16383], bank5 [0:16383];
    reg [21:0] dma_addr, pending_addr;
    reg [7:0] pending_byte;
    reg dma_pending;
    integer staged_bytes, cleared_bytes, commit_ready_delay, commit_timer;
    reg [7:0] config_value, profile_value, options_value, commit_value, diag_value;
    reg [7:0] boot_error, terminal_sd_status;
    reg commit_done, saw_d4_completion;
    reg [2:0] border;
    integer config_writes, profile_writes, options_writes, commit_writes;
    integer diag_writes, border_writes, initial_polls, commit_polls, done_polls;
    integer halt_fetches;
    reg [15:0] halt_fetch_addr;

    wire [7:0] port_number = boot_addr[7:0];
    wire loader_io = boot_req && boot_io && port_number >= 8'hd6 && port_number <= 8'hde;
    wire commit_ready = commit_ready_delay == 3000;
    wire dma_accept = mem_ready && !dma_pending && tick % 7 == 1;
    wire [7:0] loader_rdata = port_number == 8'hda
        ? {1'b0, commit_done, commit_ready, mem_ready, clocks_ready, 3'b000}
        : port_number == 8'hdb ? boot_error : 8'hff;
    assign boot_ready = loader_io ? port_number != 8'hd9 || dma_accept : adapter_ready;
    assign boot_rdata = loader_io ? loader_rdata : adapter_rdata;

    always @(posedge clk_sys) begin
        if (!rst_n) begin
            boot_overlay <= 1;
            mem_rvalid <= 0;
            mem_rdata <= 8'hff;
            dma_addr <= 0;
            dma_pending <= 0;
            staged_bytes <= 0;
            cleared_bytes <= 0;
            commit_ready_delay <= 0;
            commit_timer <= 0;
            commit_done <= retained_error;
            boot_error <= retained_error ? PROMOTION_FAILED : 8'h00;
            config_value <= 0;
            profile_value <= 0;
            options_value <= 0;
            commit_value <= 0;
            diag_value <= 8'hff;
            border <= 0;
            terminal_sd_status <= 0;
            saw_d4_completion <= 0;
            config_writes <= 0;
            profile_writes <= 0;
            options_writes <= 0;
            commit_writes <= 0;
            diag_writes <= 0;
            border_writes <= 0;
            initial_polls <= 0;
            commit_polls <= 0;
            done_polls <= 0;
            halt_fetches <= 0;
            halt_fetch_addr <= 0;
        end else begin
            // Check the CPU-facing request before the adapter can mask it.
            if ((!mem_ready || !clocks_ready) && (mem_req ||
                (boot_req && !boot_io && boot_addr >= 16'h4000)))
                $fatal(1, "CPU touched SDRAM before readiness (CPU address %04h)", boot_addr);

            mem_rvalid <= 0;
            if (mem_req && mem_accept) begin
                if (mem_addr < 22'h040000 || mem_addr > 22'h049fff)
                    $fatal(1, "Unexpected CPU SDRAM access %06h", mem_addr);
                if (mem_we)
                    scratch[mem_addr[15:0]] <= mem_wdata;
                else begin
                    mem_rvalid <= 1;
                    mem_rdata <= scratch[mem_addr[15:0]];
                end
            end

            dma_pending <= 0;
            if (dma_pending) begin
                if (staged_bytes < 16384 && pending_addr == STAGE + staged_bytes[21:0]) begin
                    staging[pending_addr[13:0]] <= pending_byte;
                    staged_bytes <= staged_bytes + 1;
                end else if (staged_bytes == 16384 && cleared_bytes < 16384 &&
                             pending_addr == BANK5 + cleared_bytes[21:0]) begin
                    bank5[pending_addr[13:0]] <= pending_byte;
                    cleared_bytes <= cleared_bytes + 1;
                end else
                    $fatal(1, "Unexpected DMA address %06h after %0d staging and %0d bank writes",
                           pending_addr, staged_bytes, cleared_bytes);
            end

            if (cleared_bytes == 16384 && !commit_ready)
                commit_ready_delay <= commit_ready_delay + 1;
            if (commit_timer != 0) begin
                commit_timer <= commit_timer - 1;
                if (commit_timer == 1) begin
                    if (done_polls == 0)
                        $fatal(1, "Firmware did not poll DAh after requesting commit");
                    commit_done <= 1;
                    boot_error <= reject_commit ? PROMOTION_FAILED : 8'h00;
                    boot_overlay <= reject_commit;
                end
            end

            if (boot_req && boot_ready && boot_io) begin
                if (boot_we) begin
                    if ((!mem_ready || !clocks_ready) && port_number >= 8'hd0 && port_number <= 8'hd9)
                        $fatal(1, "Started staging before readiness");
                    case (port_number)
                        8'hd6: dma_addr[7:0] <= boot_wdata;
                        8'hd7: dma_addr[15:8] <= boot_wdata;
                        8'hd8: dma_addr[21:16] <= boot_wdata[5:0];
                        8'hd9: begin
                            dma_pending <= 1;
                            pending_addr <= dma_addr;
                            pending_byte <= boot_wdata;
                            dma_addr <= dma_addr + 22'd1;
                        end
                        8'hda: begin
                            if (!commit_ready)
                                $fatal(1, "Profile written before commit ready");
                            config_value <= boot_wdata;
                            config_writes <= config_writes + 1;
                        end
                        8'hdb: begin
                            profile_value <= boot_wdata;
                            profile_writes <= profile_writes + 1;
                        end
                        8'hdc: begin
                            options_value <= boot_wdata;
                            options_writes <= options_writes + 1;
                        end
                        8'hdd: begin
                            diag_value <= boot_wdata;
                            diag_writes <= diag_writes + 1;
                        end
                        8'hde: begin
                            if (omit_token || retained_error || !commit_ready || dma_pending ||
                                commit_writes != 0 || staged_bytes != 16384 || cleared_bytes != 16384 ||
                                boot_wdata !== 8'h07 || diag_value !== 8'h00 || border !== 3'd1 ||
                                {config_value, profile_value, options_value} !== 24'h617100 ||
                                config_writes != 1 || profile_writes != 1 || options_writes != 1)
                                $fatal(1, "Invalid commit request or incomplete staging/RAM initialization");
                            commit_value <= boot_wdata;
                            commit_writes <= commit_writes + 1;
                            commit_timer <= 3000;
                        end
                        8'hfe: begin
                            border <= boot_wdata[2:0];
                            border_writes <= border_writes + 1;
                        end
                        default: ; // SD commands are handled by the real bridge.
                    endcase
                end else if (port_number == 8'hda) begin
                    if (!mem_ready || !clocks_ready)
                        initial_polls <= initial_polls + 1;
                    if (cleared_bytes == 16384 && !commit_ready)
                        commit_polls <= commit_polls + 1;
                    if (commit_writes != 0 && !commit_done)
                        done_polls <= done_polls + 1;
                end else if (port_number == 8'hdb && !commit_done) begin
                    $fatal(1, "Firmware read boot_error before commit completion");
                end else if (port_number == 8'hd4 && !boot_rdata[0]) begin
                    terminal_sd_status <= boot_rdata;
                    saw_d4_completion <= 1;
                end else if (port_number == 8'hd9) begin
                    $fatal(1, "Unexpected DMA read");
                end
            end

            if (border == 3'd2 && boot_req && boot_ready) begin
                // T80 repeatedly fetches at a fixed PC once HALT executes.
                if (boot_io || boot_we || core.m1_n || boot_addr >= 16'h1000 ||
                    (halt_fetches == 0 && boot_rdata !== 8'h76) ||
                    (halt_fetches > 1 && boot_addr !== halt_fetch_addr))
                    $fatal(1, "CPU did not remain halted after reporting the error");
                halt_fetch_addr <= boot_addr;
                halt_fetches <= halt_fetches + 1;
            end
        end
    end

    task reset_boot;
        input token_failure, commit_failure, restart_after_failure;
        begin
            @(negedge clk_sys);
            rst_n = 0;
            omit_token = token_failure;
            reject_commit = commit_failure;
            retained_error = restart_after_failure;
            mem_ready = 0;
            clocks_ready = 0;
            repeat (8) @(negedge clk_sys);
            rst_n = 1;
        end
    endtask

    task check_error;
        input [7:0] expected_diag;
        begin
            wait (halt_fetches >= 8);
            if (!boot_overlay || border !== 3'd2 || border_writes != 2 ||
                diag_value !== expected_diag || diag_writes != 2)
                $fatal(1, "Error expected lamp %02h and red border, saw lamp %02h and border %0d",
                       expected_diag, diag_value, border);
        end
    endtask

    task check_load_and_sd_error;
        integer image_index;
        reg [5:0] expected_lba;
        begin
            reset_boot(0, 0, 0);
            clocks_ready = 1;
            wait (initial_polls >= 4);
            @(negedge clk_sys);
            mem_ready = 1;
            wait (!boot_overlay);
            if (cmd17_count != 32 || commit_writes != 1 || commit_polls == 0 ||
                {config_value, profile_value, options_value, commit_value, diag_value} !== 40'h6171000700 ||
                border !== 3'd1 || border_writes != 1 || diag_writes != 1)
                $fatal(1, "Happy path did not stage all sectors and commit the TK90X profile");
            for (image_index = 0; image_index < 16384; image_index = image_index + 1) begin
                expected_lba = image_index[14:9] + 6'd1;
                if (staging[image_index] !== payload(expected_lba, image_index[8:0]))
                    $fatal(1, "Staging data mismatch at %06h", STAGE + image_index[21:0]);
                if (bank5[image_index] !== 8'h00)
                    $fatal(1, "Bank 5 clear mismatch at %06h", BANK5 + image_index[21:0]);
            end
            $display("PASS TK90X boot: readiness, 32 SDHC sectors, bank 5 clear and 60 Hz profile commit");

            reset_boot(1, 0, 0);
            mem_ready = 1;
            wait (initial_polls >= 4);
            @(negedge clk_sys);
            clocks_ready = 1;
            check_error(TOKEN_TIMEOUT);
            if (cmd17_count != 1 || !saw_d4_completion || terminal_sd_status !== TOKEN_TIMEOUT ||
                diag_value !== terminal_sd_status || commit_writes != 0 || staged_bytes != 0 || cleared_bytes != 0)
                $fatal(1, "SD error did not stop staging and commit after LBA 1");
            $display("PASS TK90X boot: LBA 1 token timeout reports D4h status 42h and halts");
        end
    endtask

    task check_commit_rejection;
        begin
            reset_boot(0, 1, 0);
            clocks_ready = 1;
            mem_ready = 1;
            check_error(PROMOTION_FAILED);
            if (!commit_done || commit_writes != 1 || cmd17_count != 32)
                $fatal(1, "Promotion failure was not reported after one complete staging attempt");
            $display("PASS TK90X boot: failed commit reports DBh status 05h and halts");
        end
    endtask

    task check_retained_error;
        begin
            reset_boot(0, 0, 1);
            clocks_ready = 1;
            check_error(PROMOTION_FAILED);
            if (commit_writes != 0 || cmd17_count != 0 || staged_bytes != 0)
                $fatal(1, "CPU restart lost the retained promotion error");
            $display("PASS TK90X boot: retained promotion error halts before SDRAM is ready");
        end
    endtask

    initial begin
        miso = 1;
        cmd17_count = 0;
        high_clocks = 0;
        if ($test$plusargs("commit_rejection")) begin
            check_commit_rejection;
        end else begin
            check_load_and_sd_error;
            check_retained_error;
        end
        $finish;
    end

    initial #600000000 $fatal(1, "Boot watchdog expired");
endmodule
