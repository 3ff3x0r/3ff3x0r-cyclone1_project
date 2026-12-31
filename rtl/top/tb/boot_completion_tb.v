`timescale 1ns/1ps

module boot_completion_tb;
    localparam [7:0] SD_BYTE = 8'ha6;
    reg clk_sys = 1'b0, rst_n = 1'b0;
    always #5 clk_sys = !clk_sys;

    integer tick = 0;
    always @(negedge clk_sys) tick = tick + 1;
    wire ce_cpu = tick % 24 == 12;
    wire ce_ula = tick % 12 == 0;
    wire boot_req, boot_io, boot_we, boot_ready;
    wire [15:0] boot_addr;
    wire [7:0] boot_wdata, boot_rdata;

    wire clk_cpu;
    cpu_clock_model #(.FABRIC_PERIOD_PS(10000)) cpu_clock (clk_cpu);
    core_subsystem core (
        .clk_sys(clk_sys), .clk_cpu(clk_cpu), .rst_n(rst_n), .cpu_reset_n(rst_n), .guest_reset_n(1'b0),
        .cpu_quiesce(1'b0), .boot_overlay(1'b1), .cfg_valid(1'b0),
        .cfg_timing_id(3'd0), .cfg_paging_id(3'd0), .cfg_rom_valid_mask(4'd0),
        .cfg_psg_enable(1'b0), .cfg_disk_kind(2'd0), .cfg_input_map_id(2'd0),
        .cfg_joy1_b_map(2'd0), .cfg_joy2_b_map(2'd0),
        .cfg_turbo(1'b0), .cfg_snap_boot(1'b0), .cfg_divmmc_en(1'b0),
        .nmi_trigger(1'b0), .divmmc_nmi_trigger(1'b0), .nmi_done(),
        .ce_cpu(ce_cpu), .ce_ula(ce_ula), .ce_psg(1'b0),
        .mem_ready(1'b1), .cpu_mem_accept(1'b0), .cpu_mem_rvalid(1'b0),
        .cpu_mem_rdata(8'd0), .screen_rd_valid(1'b0), .screen_rd_data(8'd0),
        .key_matrix_n({40{1'b1}}), .joy1(6'd0), .joy2(6'd0), .ear_bit(1'b1),
        .ay_rdata(8'hff), .ay_dbg_sel(4'd0),
        .snap_7ffd(), .snap_1ffd(), .snap_border(), .snap_beeper(), .snap_mic(),
        .snap_im(), .snap_ay_sel(), .snap_psg_en(),
        .disk_rdata(8'hff), .uart_rdata(8'hff), .divmmc_spi_rdata(8'hff),
        .boot_bus_req(boot_req), .boot_bus_io(boot_io), .boot_bus_we(boot_we),
        .boot_bus_addr(boot_addr), .boot_bus_wdata(boot_wdata),
        .boot_bus_ready(boot_ready), .boot_bus_rdata(boot_rdata)
    );

    wire spi_ready;
    wire [7:0] spi_rdata;
    wire mem_req, mem_we;
    wire [21:0] mem_addr;
    wire [7:0] mem_wdata;
    // Backpressure the boot RAM write until a scheduled positive phase.
    wire mem_accept = ce_cpu;
    boot_bus_adapter adapter (
        .clk_sys(clk_sys), .rst_n(rst_n), .boot_overlay(1'b1), .mem_ready(1'b1),
        .boot_bus_req(boot_req), .boot_bus_io(boot_io), .boot_bus_we(boot_we),
        .boot_bus_addr(boot_addr), .boot_bus_wdata(boot_wdata),
        .boot_bus_ready(boot_ready), .boot_bus_rdata(boot_rdata),
        .loader_regs_ready(1'b1), .loader_regs_rdata(8'hff),
        .epcs_ready(1'b1), .epcs_rdata(8'hff),
        .spi_bridge_ready(spi_ready), .spi_bridge_rdata(spi_rdata),
        .uart_rdata(8'hff),
        .boot_mem_req(mem_req), .boot_mem_accept(mem_accept), .boot_mem_we(mem_we),
        .boot_mem_addr(mem_addr), .boot_mem_wdata(mem_wdata),
        .boot_mem_rvalid(1'b0), .boot_mem_rdata(8'd0)
    );

    wire data_read = boot_io && !boot_we && boot_addr[7:0] == 8'hf3;
    // Stall F3h read until raw_spi_master finishes shifting (INIT_HALF_CYCLES=28 -> 448 clk_sys)
    // and then hold until a negative phase boundary so the CPU stalls across a phase.
    wire spi_ctrl_we, spi_ctrl_cs_n, spi_ctrl_fast_clk, spi_tx_start;
    wire [7:0] spi_tx_data, spi_rx_data;
    wire spi_busy, spi_done, spi_idle, spi_cs_n_reg, spi_fast_clk_reg;
    wire spi_cs_n, spi_sck, spi_mosi;
    reg  spi_miso = SD_BYTE[7];
    reg  [7:0] slave_tx = SD_BYTE;
    reg  prev_sck = 1'b0;

    always @(posedge clk_sys) begin
        if (!rst_n) begin
            slave_tx <= SD_BYTE;
            spi_miso <= SD_BYTE[7];
            prev_sck <= 1'b0;
        end else begin
            if (!spi_sck && prev_sck) begin
                slave_tx <= {slave_tx[6:0], 1'b1};
                spi_miso <= slave_tx[6];
            end
            prev_sck <= spi_sck;
        end
    end

    boot_spi_bridge spi_bridge (
        .rst_n(rst_n), .boot_overlay(1'b1), .sd_owner_boot(1'b1), .media_quiesce(1'b0),
        .boot_bus_req(boot_req), .boot_bus_io(boot_io), .boot_bus_we(boot_we),
        .boot_bus_addr(boot_addr), .boot_bus_wdata(boot_wdata),
        .boot_bus_ready(spi_ready), .boot_bus_rdata(spi_rdata),
        .ctrl_we(spi_ctrl_we), .ctrl_cs_n(spi_ctrl_cs_n), .ctrl_fast_clk(spi_ctrl_fast_clk),
        .tx_start(spi_tx_start), .tx_data(spi_tx_data),
        .rx_data(spi_rx_data), .busy(spi_busy),
        .cs_n_reg(spi_cs_n_reg), .fast_clk_reg(spi_fast_clk_reg)
    );

    raw_spi_master #(
        .INIT_HALF_CYCLES(8'd28),
        .FAST_HALF_CYCLES(8'd2)
    ) spi_master (
        .clk_sys(clk_sys), .rst_n(rst_n), .quiesce(1'b0),
        .ctrl_we(spi_ctrl_we), .ctrl_cs_n(spi_ctrl_cs_n), .ctrl_fast_clk(spi_ctrl_fast_clk),
        .tx_start(spi_tx_start), .tx_data(spi_tx_data),
        .rx_data(spi_rx_data), .busy(spi_busy), .done(spi_done), .idle(spi_idle),
        .cs_n_reg(spi_cs_n_reg), .fast_clk_reg(spi_fast_clk_reg),
        .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(spi_miso)
    );

    task fail;
        input [8*96-1:0] reason;
        begin
            $display("FAIL boot completion: %0s (tick %0d)", reason, tick);
            $stop;
        end
    endtask

    integer data_waits = 0, data_accepts = 0;
    integer data_consumes = 0, writes = 0;
    reg data_sample_pending = 0;
    always @(posedge clk_sys) begin
        if (rst_n) begin
            if (data_read && boot_req && !spi_ready)
                data_waits = data_waits + 1;

            if (data_read && boot_ready) begin
                if (data_accepts != 0 || data_waits == 0)
                    fail("SPI DATA read did not stall while SPI shifter was busy");
                if (core.read_done || core.cpu_DI !== 8'hff || boot_rdata !== SD_BYTE)
                    fail("SPI DATA was visible to the CPU before the accepting edge");
                data_accepts <= data_accepts + 1;
            end

            if (mem_req && mem_accept) begin
                if (writes != 0 || !mem_we || mem_addr !== 22'h014000 ||
                    mem_wdata !== SD_BYTE || data_consumes != 1)
                    fail("CPU did not store the single SPI DATA byte exactly once");
                if (!boot_ready || !core.pos_phase || core.cpu_ce_p !== 1'b0)
                    fail("RAM write acceptance did not stall the scheduled positive phase");
                writes = writes + 1;
            end

            if (data_accepts != 0 && core.io_cycle && boot_addr[7:0] == 8'hf3 && !core.boot_we_r) begin
                if (boot_req || boot_rdata !== 8'hff || !core.access_taken ||
                    !core.read_done || core.read_data !== SD_BYTE || core.cpu_DI !== SD_BYTE)
                    fail("SPI DATA read did not hold the registered byte after acceptance");
                if (core.cpu_ce_n) begin
                    if (data_sample_pending || data_consumes != 0)
                        fail("SPI DATA scheduled more than one CPU sample");
                    data_sample_pending <= 1'b1;
                end
            end
        end
    end

    always @(posedge clk_cpu) begin
        if (rst_n && data_sample_pending && core.cpu_bridge.cpu_ce_n) begin
            if (core.cpu_bridge.cpu_data_in !== SD_BYTE)
                fail("T80pa did not receive the snapshotted SPI DATA byte");
            #1;
            if (core.cpu_bridge.cpu_iorq_n)
                data_consumes = data_consumes + 1;
            data_sample_pending <= 1'b0;
        end
    end

    initial begin
        repeat (3) @(negedge clk_sys);
        // LD A,0 / OUT (F2),A (CS=0, slow) / LD A,FF / OUT (F3),A /
        // IN A,(F3) (stalls until SPI finishes!) / LD (4000),A / HALT.
        {adapter.boot_rom[0], adapter.boot_rom[1], adapter.boot_rom[2], adapter.boot_rom[3],
         adapter.boot_rom[4], adapter.boot_rom[5], adapter.boot_rom[6], adapter.boot_rom[7],
         adapter.boot_rom[8], adapter.boot_rom[9], adapter.boot_rom[10], adapter.boot_rom[11],
         adapter.boot_rom[12], adapter.boot_rom[13], adapter.boot_rom[14]}
            = 120'h3e00_d3f2_3eff_d3f3_dbf3_320040_76;
        rst_n = 1'b1;
        wait (writes == 1);
        repeat (150) @(negedge clk_sys);
        if (data_accepts != 1 || data_waits == 0 ||
            data_consumes != 1 || writes != 1)
            fail("Unexpected number of SPI DATA reads or RAM writes");
        $display("PASS boot completion: phase-aligned RAM write and stalled SPI DATA read each complete once (waits=%0d)", data_waits);
        $finish;
    end

    initial begin
        #100000;
        fail("Timeout waiting for the boot program");
    end
endmodule
