`timescale 1ns/1ps

module boot_loader_regs_tb;
    reg clk_sys = 0;
    always #5 clk_sys = ~clk_sys;

    reg rst_n = 1, boot_overlay = 1, media_quiesce = 0;
    reg mem_ready = 0, clocks_ready = 0;
    wire loader_regs_idle;
    reg sd_path_idle = 1;
    wire sd_remount, speaker_level;
    wire [39:0] keys_n = ~{5'd31, 5'd16, 5'd9, 5'd8, 5'd4, 5'd2, 5'd1, 5'd0};
    reg boot_bus_req = 0, boot_bus_io = 0, boot_bus_we = 0;
    reg [15:0] boot_bus_addr = 0;
    reg [7:0] boot_bus_wdata = 0;
    wire boot_bus_ready;
    wire [7:0] boot_bus_rdata;

    wire ext_ld_mem_req, ext_ld_mem_we;
    wire [21:0] ext_ld_mem_addr;
    wire [7:0] ext_ld_mem_wdata;
    reg ext_ld_mem_accept = 0, ext_ld_mem_rvalid = 0;
    reg [7:0] ext_ld_mem_rdata = 0;

    wire [3:0] pending_profile_id, pending_rom_valid_mask;
    wire [1:0] pending_ram_size_id, pending_disk_kind, pending_input_map_id;
    wire [1:0] pending_joy1_b_map, pending_joy2_b_map;
    wire [2:0] pending_timing_id, pending_paging_id;
    wire [15:0] pending_rom_set_id;
    wire pending_psg_enable, pending_tap_mounted;
    wire [21:0] pending_tap_base;
    wire [31:0] pending_tap_length;
    reg boot_recovery = 0, boot_commit_ready = 0, boot_commit_done = 0;
    reg [7:0] boot_error = 0;
    wire boot_commit_valid, boot_stage_ok, boot_ram_init_ok, loader_diag_active;
    wire [7:0] loader_diag_code;

    boot_loader_regs dut (
        .clk_sys(clk_sys), .rst_n(rst_n), .boot_overlay(boot_overlay),
        .media_quiesce(media_quiesce), .mem_ready(mem_ready), .clocks_ready(clocks_ready),
        .loader_regs_idle(loader_regs_idle),
        .key_matrix_n(keys_n), .joy1(6'h23), .joy2(6'h14),
        .sd_path_idle(sd_path_idle), .sd_remount(sd_remount), .speaker_level(speaker_level),
        .boot_bus_req(boot_bus_req), .boot_bus_io(boot_bus_io), .boot_bus_we(boot_bus_we),
        .boot_bus_addr(boot_bus_addr), .boot_bus_wdata(boot_bus_wdata),
        .boot_bus_ready(boot_bus_ready), .boot_bus_rdata(boot_bus_rdata),
        .ext_ld_mem_req(ext_ld_mem_req), .ext_ld_mem_accept(ext_ld_mem_accept),
        .ext_ld_mem_addr(ext_ld_mem_addr), .ext_ld_mem_we(ext_ld_mem_we),
        .ext_ld_mem_wdata(ext_ld_mem_wdata), .ext_ld_mem_rvalid(ext_ld_mem_rvalid),
        .ext_ld_mem_rdata(ext_ld_mem_rdata),
        .pending_profile_id(pending_profile_id), .pending_ram_size_id(pending_ram_size_id),
        .pending_timing_id(pending_timing_id), .pending_paging_id(pending_paging_id),
        .pending_rom_set_id(pending_rom_set_id), .pending_rom_valid_mask(pending_rom_valid_mask),
        .pending_psg_enable(pending_psg_enable), .pending_disk_kind(pending_disk_kind),
        .pending_input_map_id(pending_input_map_id), .pending_joy1_b_map(pending_joy1_b_map),
        .pending_joy2_b_map(pending_joy2_b_map),
        .pending_turbo(), .pending_snap_boot(), .pending_divmmc_en(), .pending_vol_preset(),
        .pending_tap_mounted(pending_tap_mounted),
        .pending_tap_base(pending_tap_base), .pending_tap_length(pending_tap_length),
        .boot_recovery(boot_recovery), .boot_nmi_frozen(1'b0),
        .snap_7ffd(6'd0), .snap_1ffd(4'd0), .snap_border(3'd0),
        .snap_beeper(1'b0), .snap_mic(1'b0), .snap_im(2'd0),
        .snap_ay_sel(4'd0), .snap_psg_en(1'b0),
        .boot_commit_valid(boot_commit_valid),
        .boot_commit_ready(boot_commit_ready), .boot_stage_ok(boot_stage_ok),
        .boot_ram_init_ok(boot_ram_init_ok), .boot_commit_done(boot_commit_done),
        .boot_error(boot_error), .loader_diag_active(loader_diag_active),
        .loader_diag_code(loader_diag_code)
    );

    task check;
        input condition;
        input [8*88-1:0] message;
        begin
            if (condition !== 1'b1) begin
                $display("FAIL at %0t: %0s", $time, message);
                $stop;
            end
        end
    endtask

    task tick;
        begin
            @(posedge clk_sys);
            #1;
        end
    endtask

    // Match core_subsystem's boot_req_r timing: boot_bus_addr is stable
    // at least one clk_sys cycle before boot_bus_req asserts.
    task drive_bus;
        input io, we;
        input [15:0] address;
        input [7:0] data;
        begin
            @(negedge clk_sys);
            boot_bus_req = 0;
            boot_bus_addr = address;
            @(negedge clk_sys);
            boot_bus_req = 1;
            boot_bus_io = io;
            boot_bus_we = we;
            boot_bus_addr = address;
            boot_bus_wdata = data;
        end
    endtask

    task write_reg;
        input [15:0] port_address;
        input [7:0] data;
        begin
            drive_bus(1, 1, port_address, data);
            #1;
            check(boot_bus_ready && !ext_ld_mem_req, "register write must complete locally");
            tick;
        end
    endtask

    task read_reg;
        input [15:0] port_address;
        input [7:0] expected;
        begin
            drive_bus(1, 0, port_address, 0);
            #1;
            if (boot_bus_rdata !== expected)
                $display("Port %h read %h, expected %h", port_address, boot_bus_rdata, expected);
            check(boot_bus_ready && !ext_ld_mem_req && boot_bus_rdata == expected,
                  "register read must complete locally with the expected value");
            tick;
        end
    endtask

    task expect_unselected;
        begin
            #1;
            check(!boot_bus_ready && boot_bus_rdata == 8'hff && !ext_ld_mem_req &&
                  !ext_ld_mem_we && loader_regs_idle, "unselected bus must be idle");
            tick;
        end
    endtask

    task check_config;
        input [7:0] config_byte, profile_byte;
        input [6:0] options;
        begin
            check({pending_ram_size_id, pending_timing_id, pending_paging_id} == config_byte,
                  "RAM size, timing and paging fields");
            check({pending_profile_id, pending_rom_valid_mask} == profile_byte,
                  "profile and ROM mask fields");
            check({pending_psg_enable, pending_disk_kind, pending_input_map_id,
                   pending_joy1_b_map} == options, "PSG, disk, inputs and joystick fields");
            check(pending_rom_set_id == 16'h0001 && pending_joy2_b_map == 0 &&
                  !pending_tap_mounted && pending_tap_base == 0 && pending_tap_length == 0,
                  "menu descriptor fields must hold their defaults");
        end
    endtask

    task check_reset;
        begin
            check_config(0, 0, 0);
            check(!sd_remount && !speaker_level, "reset menu tools");
            check(!boot_commit_valid && !boot_stage_ok && !boot_ram_init_ok &&
                  !loader_diag_active && loader_diag_code == 0, "reset commit and diagnostics");
            check(loader_regs_idle && !boot_bus_ready && !ext_ld_mem_req &&
                  !ext_ld_mem_we && ext_ld_mem_addr == 0, "reset bus and DMA address");
        end
    endtask

    task set_dma_addr;
        input [7:0] high_byte;
        input [15:0] low_bytes;
        begin
            write_reg(16'h11d6, low_bytes[7:0]);
            write_reg(16'h22d7, low_bytes[15:8]);
            write_reg(16'h33d8, high_byte);
        end
    endtask

    task expect_dma_offer;
        input we;
        input [21:0] address;
        input [7:0] data;
        begin
            #1;
            check(ext_ld_mem_req && !loader_regs_idle && ext_ld_mem_addr == address &&
                  ext_ld_mem_we == we && (!we || ext_ld_mem_wdata == data),
                  "DMA request must present the expected address, direction and write byte");
            check(boot_bus_ready == (we && ext_ld_mem_accept), "only write acceptance retires here");
            tick;
        end
    endtask

    task expect_read_wait;
        input [21:0] address;
        begin
            #1;
            check(!ext_ld_mem_req && !ext_ld_mem_we && !loader_regs_idle && !boot_bus_ready &&
                  ext_ld_mem_addr == address, "accepted read must wait at the same DMA address");
            tick;
        end
    endtask

    task return_read;
        input [7:0] data;
        begin
            ext_ld_mem_rdata = data;
            ext_ld_mem_rvalid = 1;
            #1;
            check(boot_bus_ready && boot_bus_rdata == data && !ext_ld_mem_req && !loader_regs_idle,
                  "CPU must take the read byte on the response edge");
            tick;
            ext_ld_mem_rvalid = 0;
        end
    endtask

    integer read_count = 0, write_count = 0;
    reg read_outstanding = 0;
    always @(posedge clk_sys) begin
        if (!rst_n) begin
            read_outstanding <= 0;
        end else begin
            if (ext_ld_mem_req) begin
                check(!read_outstanding && boot_overlay && mem_ready && !media_quiesce,
                      "memory request violated drain or ownership rules");
                if (ext_ld_mem_accept) begin
                    if (ext_ld_mem_we)
                        write_count <= write_count + 1;
                    else begin
                        read_count <= read_count + 1;
                        read_outstanding <= 1;
                    end
                end
            end
            if (ext_ld_mem_rvalid) begin
                check(read_outstanding, "test memory returned a byte without an accepted read");
                read_outstanding <= 0;
            end
        end
    end

    initial begin
        #10000;
        $display("FAIL: boot_loader_regs_tb timeout");
        $stop;
    end

    initial begin
        #2 rst_n = 0;
        drive_bus(1, 1, 16'habd6, 8'hff);
        #1;
        check_reset;
        tick;
        drive_bus(1, 1, 16'habd9, 8'hff);
        mem_ready = 1;
        ext_ld_mem_accept = 1;
        #1;
        check_reset;
        tick;
        @(negedge clk_sys);
        rst_n = 1;
        boot_bus_req = 0;
        boot_bus_addr = 16'habd6;
        expect_unselected;

        // Mapping boundaries, including memory cycles ending in a loader port.
        drive_bus(0, 1, 16'h12d9, 8'hff);
        expect_unselected;
        drive_bus(0, 1, 16'h23de, 8'h07);
        expect_unselected;
        drive_bus(1, 1, 16'h34d5, 8'hff);
        expect_unselected;
        drive_bus(1, 0, 16'h45df, 0);
        expect_unselected;
        drive_bus(1, 0, 16'h45f1, 0);
        expect_unselected;
        read_reg(16'ha5e0, 0);
        read_reg(16'ha5e1, 1);
        read_reg(16'ha5e2, 2);
        read_reg(16'ha5e3, 4);
        read_reg(16'ha5e4, 8);
        read_reg(16'ha5e5, 9);
        read_reg(16'ha5e6, 16);
        read_reg(16'ha5e7, 31);
        read_reg(16'ha5e8, 8'h23);
        read_reg(16'ha5e9, 8'h14);
        write_reg(16'h78f0, 3);
        check(speaker_level && sd_remount, "speaker high and SD retry");
        read_reg(16'h78f0, 3);
        check(!sd_remount, "SD retry must be a single clock");
        sd_path_idle = 0;
        write_reg(16'h78f0, 2);
        check(!speaker_level && !sd_remount, "busy SD retry ignored");
        sd_path_idle = 1;
        media_quiesce = 1;
        write_reg(16'h78f0, 3);
        check(!sd_remount, "quiesce gates SD retry");
        media_quiesce = 0;
        boot_overlay = 0;
        drive_bus(1, 1, 16'h78f0, 3);
        expect_unselected;
        check(!speaker_level && !sd_remount, "guest must silence speaker and ignore tools");
        drive_bus(1, 1, 16'h56dd, 8'hff);
        expect_unselected;
        drive_bus(1, 1, 16'h67d9, 8'hff);
        expect_unselected;
        check(!boot_commit_valid && !loader_diag_active, "unselected writes had side effects");
        boot_overlay = 1;
        mem_ready = 0;
        ext_ld_mem_accept = 0;
        read_reg(16'h78d6, 8'h00);
        read_reg(16'h89d7, 8'h00);
        read_reg(16'h9ad8, 8'h00);
        read_reg(16'habda, 8'h00);
        read_reg(16'hbcdb, 8'h00);
        read_reg(16'hcddc, 8'h00);

        set_dma_addr(8'hc3, 16'h8765);
        read_reg(16'h81d6, 8'h65);
        read_reg(16'h92d7, 8'h87);
        read_reg(16'ha3d8, 8'h03);
        clocks_ready = 1;
        read_reg(16'h01da, 8'h08);
        mem_ready = 1;
        read_reg(16'h02da, 8'h18);
        boot_commit_ready = 1;
        read_reg(16'h03da, 8'h38);
        boot_recovery = 1;
        read_reg(16'h04da, 8'hb8);
        boot_error = 8'ha6;
        read_reg(16'h05db, 8'ha6);

        write_reg(16'h06da, 8'h61);
        write_reg(16'h07db, 8'h71);
        write_reg(16'h08dc, 8'hd7);
        check_config(8'h61, 8'h71, 7'h6b);
        write_reg(16'h09dd, 8'h81);
        check(loader_diag_active && loader_diag_code == 8'h81, "nonzero diagnostic enables lamps");
        read_reg(16'h0adc, 8'h81);
        read_reg(16'h0bdd, 8'h00);
        write_reg(16'h0cdd, 8'h00);
        check(!loader_diag_active && loader_diag_code == 0, "zero diagnostic disables lamps");
        read_reg(16'h0ddc, 8'h00);
        write_reg(16'h0ede, 8'hfa);
        check(boot_stage_ok && !boot_ram_init_ok && !boot_commit_valid, "DEh stage flag only");
        write_reg(16'h0fde, 8'h04);
        check(!boot_stage_ok && boot_ram_init_ok && !boot_commit_valid, "DEh RAM flag only");
        read_reg(16'h10de, 8'h00);

        // Hold the first write through backpressure, then accept the next two on adjacent edges.
        set_dma_addr(8'hff, 16'hfffe);
        read_reg(16'h10d8, 8'h3f);
        drive_bus(1, 1, 16'h02d9, 8'h76);
        expect_dma_offer(1, 22'h3ffffe, 8'h76);
        expect_dma_offer(1, 22'h3ffffe, 8'h76);
        @(negedge clk_sys);
        ext_ld_mem_accept = 1;
        expect_dma_offer(1, 22'h3ffffe, 8'h76);
        drive_bus(1, 1, 16'h01d9, 8'h89);
        expect_dma_offer(1, 22'h3fffff, 8'h89);
        drive_bus(1, 1, 16'h00d9, 8'hcd);
        expect_dma_offer(1, 22'h000000, 8'hcd);
        read_reg(16'h10d6, 8'h01);
        read_reg(16'h20d7, 8'h00);
        read_reg(16'h30d8, 8'h00);
        check(loader_regs_idle && write_count == 3, "three writes must accept exactly once each");

        // First read takes backpressure and two response wait edges. The next pair uses
        // the earliest legal response, without dropping the CPU request between reads.
        set_dma_addr(8'h3f, 16'hffff);
        drive_bus(1, 0, 16'h02d9, 0);
        ext_ld_mem_accept = 0;
        expect_dma_offer(0, 22'h3fffff, 0);
        expect_dma_offer(0, 22'h3fffff, 0);
        @(negedge clk_sys);
        ext_ld_mem_accept = 1;
        expect_dma_offer(0, 22'h3fffff, 0);
        expect_read_wait(22'h3fffff);
        expect_read_wait(22'h3fffff);
        return_read(8'h89);
        drive_bus(1, 0, 16'h01d9, 0);
        expect_dma_offer(0, 22'h000000, 0);
        return_read(8'hcd);
        drive_bus(1, 0, 16'h00d9, 0);
        expect_dma_offer(0, 22'h000001, 0);
        return_read(8'h3a);
        read_reg(16'h40d6, 8'h02);
        check(loader_regs_idle && read_count == 3, "three reads must accept exactly once each");

        // Memory startup stalls a held CPU write until memory and acceptance are ready.
        set_dma_addr(8'h01, 16'h4000);
        drive_bus(1, 1, 16'h80d9, 8'h55);
        mem_ready = 0;
        #1;
        check(!boot_bus_ready && !ext_ld_mem_req && loader_regs_idle, "D9h waits for mem_ready");
        tick;
        @(negedge clk_sys);
        mem_ready = 1;
        expect_dma_offer(1, 22'h014000, 8'h55);

        // Quiesce withdraws an unaccepted offer and retires reads and writes without advancing.
        drive_bus(1, 0, 16'h81d9, 0);
        ext_ld_mem_accept = 0;
        expect_dma_offer(0, 22'h014001, 0);
        @(negedge clk_sys);
        media_quiesce = 1;
        ext_ld_mem_accept = 1;
        #1;
        check(boot_bus_ready && boot_bus_rdata == 8'hff && !ext_ld_mem_req && loader_regs_idle,
              "quiesce must retire an unaccepted read with FFh");
        tick;
        drive_bus(1, 1, 16'h82d9, 8'hff);
        #1;
        check(boot_bus_ready && !ext_ld_mem_req && !ext_ld_mem_we && loader_regs_idle,
              "quiesce must retire an unaccepted write without SDRAM activity");
        tick;
        drive_bus(1, 0, 16'h83d9, 0);
        media_quiesce = 0;
        expect_dma_offer(0, 22'h014001, 0);
        @(negedge clk_sys);
        media_quiesce = 1;
        mem_ready = 0;
        expect_read_wait(22'h014001);
        return_read(8'hbe);
        read_reg(16'h90d6, 8'h02);
        check(loader_regs_idle, "read accepted before quiesce drained");

        // A read abandoned by overlay loss must not reply to a new loader session.
        drive_bus(1, 0, 16'h84d9, 0);
        mem_ready = 1;
        media_quiesce = 0;
        expect_dma_offer(0, 22'h014002, 0);
        @(negedge clk_sys);
        boot_overlay = 0;
        expect_read_wait(22'h014002);
        drive_bus(1, 0, 16'h85d9, 0);
        boot_overlay = 1;
        ext_ld_mem_rvalid = 1;
        expect_read_wait(22'h014002);
        @(negedge clk_sys);
        ext_ld_mem_rvalid = 0;
        expect_dma_offer(0, 22'h014002, 0);
        return_read(8'hef);
        read_reg(16'h91d6, 8'h03);
        check(read_count == 6 && write_count == 4 && loader_regs_idle, "unexpected DMA transfer count");

        // TK90X 60 Hz, 48 KiB fixed paging and ROM slot 0.
        boot_commit_ready = 0;
        write_reg(16'h01da, 8'h61);
        write_reg(16'h02db, 8'h71);
        write_reg(16'h03dc, 8'h0c);
        write_reg(16'h04de, 8'h07);
        check_config(8'h61, 8'h71, 7'h06);
        check(boot_commit_valid && boot_stage_ok && boot_ram_init_ok, "commit request and flags");
        write_reg(16'h05da, 8'h00);
        write_reg(16'h06db, 8'hff);
        write_reg(16'h07dc, 8'hff);
        write_reg(16'h08de, 8'h00);
        check_config(8'h61, 8'h71, 7'h06);
        check(boot_commit_valid && boot_stage_ok && boot_ram_init_ok, "commit holds through backpressure");
        boot_commit_ready = 1;
        read_reg(16'h09da, 8'hb8);
        boot_commit_ready = 0;
        write_reg(16'h0ade, 8'h01);
        check(boot_commit_valid && boot_stage_ok && boot_ram_init_ok, "commit holds after acceptance");

        @(negedge clk_sys);
        boot_bus_req = 0;
        boot_commit_done = 1;
        tick;
        @(negedge clk_sys);
        boot_commit_done = 0;
        tick;
        check(!boot_commit_valid && boot_stage_ok && boot_ram_init_ok, "completion releases request");
        read_reg(16'h0bda, 8'hd8);
        write_reg(16'h0cde, 8'h00);
        check(!boot_stage_ok && !boot_ram_init_ok, "flags are writable after completion");
        read_reg(16'h0dda, 8'hd8);
        write_reg(16'h0ede, 8'h07);
        read_reg(16'h0fda, 8'h98);
        check(boot_commit_valid, "new commit clears sticky completion and raises valid");

        drive_bus(1, 1, 16'h10de, 8'h07);
        boot_overlay = 0;
        #1;
        check(!boot_commit_valid, "overlay loss immediately gates commit valid");
        expect_unselected;
        @(negedge clk_sys);
        boot_bus_req = 0;
        boot_overlay = 1;
        #1;
        check(!boot_commit_valid, "return to loader must rearm the commit handshake");
        check_config(8'h61, 8'h71, 7'h06);

        // Ownership loss clears valid, and an accepted commit keeps its descriptor until done.
        boot_commit_ready = 1;
        write_reg(16'h11de, 8'h07);
        read_reg(16'h12da, 8'hb8);
        @(negedge clk_sys);
        boot_commit_ready = 0;
        boot_overlay = 0;
        expect_unselected;
        boot_overlay = 1;
        write_reg(16'h13da, 8'h00);
        write_reg(16'h14de, 8'h00);
        check_config(8'h61, 8'h71, 7'h06);
        check(!boot_commit_valid && boot_stage_ok && boot_ram_init_ok,
              "accepted descriptor and flags must hold across overlay loss");
        @(negedge clk_sys);
        boot_overlay = 0;
        boot_commit_done = 1;
        expect_unselected;
        @(negedge clk_sys);
        boot_overlay = 1;
        boot_commit_done = 0;
        boot_bus_req = 0;
        read_reg(16'h15da, 8'hd8);

        write_reg(16'h33ea, 8'h01);
        write_reg(16'h33eb, 8'h00);
        write_reg(16'h33ec, 8'h08);
        check(!pending_tap_mounted && pending_tap_length == 0, "oversize tape rejected");
        write_reg(16'h33ea, 8'h00);
        check(pending_tap_mounted && pending_tap_base == 22'h080000 &&
              pending_tap_length == 32'h80000, "full cache uses inclusive last byte");
        write_reg(16'h33ec, 8'h00);
        check(!pending_tap_mounted && pending_tap_base == 0, "zero length unmounts");
        write_reg(16'h33ea, 8'h45);
        write_reg(16'h33eb, 8'h23);
        write_reg(16'h33ec, 8'h01);
        write_reg(16'h33ed, 8'h02);
        write_reg(16'h33ee, 8'hcd);
        write_reg(16'h33ef, 8'hab);
        write_reg(16'h11dd, 8'hc3);
        write_reg(16'h12de, 8'h07);
        write_reg(16'h33ea, 0);
        write_reg(16'h33ed, 0);
        write_reg(16'h33ef, 0);
        check(pending_tap_mounted && pending_tap_length == 32'h12345 &&
              pending_joy2_b_map == 2 && pending_rom_set_id == 16'habcd,
              "commit locks tape, joystick and ROM metadata");
        drive_bus(1, 0, 16'h13d9, 0);
        expect_dma_offer(0, 22'h014003, 0);
        // Reset clears pending work, commit and lamps before the next clock edge.
        #1 rst_n = 0;
        #1;
        check_reset;
        tick;
        $display("PASS boot_loader_regs_tb");
        $finish;
    end
endmodule
