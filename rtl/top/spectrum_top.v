module spectrum_top #(
    parameter integer CLK_SYS_HZ = 85909080,
    parameter BOOT_ROM_FILE = "",
    parameter BOOT_ROM_SIZE = 512,
    parameter [14:0] ROM_SLOT_BYTES = 15'd16384,
    parameter USE_INTERNAL_LOADER_REGS = 1'b0,
    parameter [0:0] EPCS_SIM_MODEL = 1'b0,
    parameter [7:0]  CORE_VER_MAJ_MIN = 8'h0a,
    parameter [7:0]  CORE_VER_PATCH   = 8'd0,
    parameter [27:0] CORE_GIT_HASH    = 28'h0000000
) (
    input  wire        clk_sys,
    input  wire        clk_cpu,
    input  wire        rst_n,
    input  wire        clk_vga,
    input  wire        rst_vga_n,

    // SDRAM physical bus
    output wire        sdram_cke,
    output wire        sdram_cs_n,
    output wire        sdram_ras_n,
    output wire        sdram_cas_n,
    output wire        sdram_we_n,
    output wire [12:0] sdram_a,
    output wire [1:0]  sdram_ba,
    output wire [1:0]  sdram_dqm,
    inout  wire [15:0] sdram_dq,

    // VGA scanout (in clk_vga domain)
    output wire [5:0]  vga_r,
    output wire [5:0]  vga_g,
    output wire [5:0]  vga_b,
    output wire        vga_hs_n,
    output wire        vga_vs_n,
    output wire        vga_blank,

    // Physical input and audio pads
    input  wire        ps2_clk,
    input  wire        ps2_data,
    input  wire [5:0]  joy1_n,
    input  wire [5:0]  joy2_n,
    output wire [5:0]  audio_l,
    output wire [5:0]  audio_r,

    // Physical SD SPI pads
    output wire        sd_cs_n,
    output wire        sd_sck,
    output wire        sd_mosi,
    input  wire        sd_miso,

    // Onboard ESP8266 UART pads (J2: esp_txd=ESP->FPGA, esp_rxd=FPGA->ESP)
    input  wire        esp_txd,
    output wire        esp_rxd,

    // External loader configuration and commit interface
    input  wire [3:0]  pending_profile_id,
    input  wire [1:0]  pending_ram_size_id,
    input  wire [2:0]  pending_timing_id,
    input  wire [2:0]  pending_paging_id,
    input  wire [15:0] pending_rom_set_id,
    input  wire [3:0]  pending_rom_valid_mask,
    input  wire        pending_psg_enable,
    input  wire [1:0]  pending_disk_kind,
    input  wire [1:0]  pending_input_map_id,
    input  wire [1:0]  pending_joy1_b_map,
    input  wire [1:0]  pending_joy2_b_map,
    // Staged media descriptor, stable until the loader samples boot_publish.
    input  wire        pending_tap_mounted,
    input  wire [21:0] pending_tap_base,
    input  wire [31:0] pending_tap_length,
    input  wire        boot_commit_valid,
    output wire        boot_commit_ready,
    input  wire        boot_stage_ok,
    input  wire        boot_ram_init_ok,
    output wire        boot_publish,
    output wire        boot_commit_done,
    output wire [7:0]  boot_error,
    output wire        boot_recovery,
    input  wire        loader_diag_active,
    input  wire [7:0]  loader_diag_code,

    // Optional external loader/media DMA port
    input  wire        ext_ld_mem_req,
    output wire        ext_ld_mem_accept,
    input  wire [21:0] ext_ld_mem_addr,
    input  wire        ext_ld_mem_we,
    input  wire [7:0]  ext_ld_mem_wdata,
    output wire        ext_ld_mem_rvalid,
    output wire [7:0]  ext_ld_mem_rdata,

    // Status outputs
    output wire        mem_ready,
    output wire        clocks_ready,
    output wire        boot_overlay,
    output wire        cfg_valid,
    output wire        cpu_mem_deadline_miss
);
    // Orchestrator & configuration wires
    wire        mem_idle;
    wire        cpu_quiesce;
    wire        cpu_quiesced;
    wire        media_quiesce;
    wire        sd_idle;
    wire        tap_idle, disk_idle, l2_idle, scan_idle, tile_idle;
    wire        loader_regs_idle;
    wire        boot_media_idle_raw = sd_idle &&
                                      (!USE_INTERNAL_LOADER_REGS || loader_regs_idle);
    reg         boot_media_idle;
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n)
            boot_media_idle <= 1'b0;
        else
            boot_media_idle <= boot_media_idle_raw && (!boot_overlay || media_quiesce);
    end
    wire        media_idle = boot_media_idle && tap_idle && disk_idle && l2_idle && scan_idle && tile_idle;

    wire        sd_owner_boot;
    wire        cpu_reset_n;
    wire        guest_reset_n;
    wire [3:0]  cfg_profile_id;
    wire [1:0]  cfg_ram_size_id;
    wire [2:0]  cfg_timing_id;
    wire [2:0]  cfg_paging_id;
    wire [15:0] cfg_rom_set_id;
    wire [3:0]  cfg_rom_valid_mask;
    wire        cfg_psg_enable;
    wire [1:0]  cfg_disk_kind;
    wire [1:0]  cfg_input_map_id;
    wire [1:0]  cfg_joy1_b_map;
    wire [1:0]  cfg_joy2_b_map;
    wire        cfg_turbo;
    wire        cfg_snap_boot;
    wire        cfg_divmmc_en;
    wire [1:0]  cfg_vol_preset;
    wire [35:0] cfg_joy1_custom;

    // Select the loader producer at elaboration.
    wire [3:0]  regs_pending_profile_id;
    wire [1:0]  regs_pending_ram_size_id;
    wire [2:0]  regs_pending_timing_id;
    wire [2:0]  regs_pending_paging_id;
    wire [15:0] regs_pending_rom_set_id;
    wire [3:0]  regs_pending_rom_valid_mask;
    wire        regs_pending_psg_enable;
    wire [1:0]  regs_pending_disk_kind;
    wire [1:0]  regs_pending_input_map_id;
    wire [1:0]  regs_pending_joy1_b_map;
    wire [1:0]  regs_pending_joy2_b_map;
    wire        regs_pending_turbo;
    wire        regs_pending_snap_boot;
    wire        regs_pending_divmmc_en;
    wire [1:0]  regs_pending_vol_preset;
    wire [35:0] regs_pending_joy1_custom;
    wire        regs_pending_tap_mounted;
    wire [21:0] regs_pending_tap_base;
    wire [31:0] regs_pending_tap_length;
    wire        regs_boot_commit_valid;
    wire        regs_boot_stage_ok;
    wire        regs_boot_ram_init_ok;
    wire        regs_loader_diag_active;
    wire        sd_remount, speaker_level;
    wire [7:0]  regs_loader_diag_code;
    wire        regs_ext_ld_mem_req;
    wire [21:0] regs_ext_ld_mem_addr;
    wire        regs_ext_ld_mem_we;
    wire [7:0]  regs_ext_ld_mem_wdata;

    wire [3:0]  loader_pending_profile_id = USE_INTERNAL_LOADER_REGS ? regs_pending_profile_id : pending_profile_id;
    wire [1:0]  loader_pending_ram_size_id = USE_INTERNAL_LOADER_REGS ? regs_pending_ram_size_id : pending_ram_size_id;
    wire [2:0]  loader_pending_timing_id = USE_INTERNAL_LOADER_REGS ? regs_pending_timing_id : pending_timing_id;
    wire [2:0]  loader_pending_paging_id = USE_INTERNAL_LOADER_REGS ? regs_pending_paging_id : pending_paging_id;
    wire [15:0] loader_pending_rom_set_id = USE_INTERNAL_LOADER_REGS ? regs_pending_rom_set_id : pending_rom_set_id;
    wire [3:0]  loader_pending_rom_valid_mask = USE_INTERNAL_LOADER_REGS ? regs_pending_rom_valid_mask : pending_rom_valid_mask;
    wire        loader_pending_psg_enable = USE_INTERNAL_LOADER_REGS ? regs_pending_psg_enable : pending_psg_enable;
    wire [1:0]  loader_pending_disk_kind = USE_INTERNAL_LOADER_REGS ? regs_pending_disk_kind : pending_disk_kind;
    wire [1:0]  loader_pending_input_map_id = USE_INTERNAL_LOADER_REGS ? regs_pending_input_map_id : pending_input_map_id;
    wire [1:0]  loader_pending_joy1_b_map = USE_INTERNAL_LOADER_REGS ? regs_pending_joy1_b_map : pending_joy1_b_map;
    wire [1:0]  loader_pending_joy2_b_map = USE_INTERNAL_LOADER_REGS ? regs_pending_joy2_b_map : pending_joy2_b_map;
    wire        loader_pending_turbo = USE_INTERNAL_LOADER_REGS && regs_pending_turbo;
    wire        loader_pending_snap_boot = USE_INTERNAL_LOADER_REGS && regs_pending_snap_boot;
    wire        loader_pending_divmmc_en = USE_INTERNAL_LOADER_REGS && regs_pending_divmmc_en;
    wire [1:0]  loader_pending_vol_preset = USE_INTERNAL_LOADER_REGS ? regs_pending_vol_preset : 2'd0;
    wire [35:0] loader_pending_joy1_custom = USE_INTERNAL_LOADER_REGS ? regs_pending_joy1_custom : 36'hfffffffff;
    wire        loader_pending_tap_mounted = USE_INTERNAL_LOADER_REGS ? regs_pending_tap_mounted : pending_tap_mounted;
    wire [21:0] loader_pending_tap_base = USE_INTERNAL_LOADER_REGS ? regs_pending_tap_base : pending_tap_base;
    wire [31:0] loader_pending_tap_length = USE_INTERNAL_LOADER_REGS ? regs_pending_tap_length : pending_tap_length;
    wire        loader_boot_commit_valid = USE_INTERNAL_LOADER_REGS ? regs_boot_commit_valid : boot_commit_valid;
    wire        loader_boot_stage_ok = USE_INTERNAL_LOADER_REGS ? regs_boot_stage_ok : boot_stage_ok;
    wire        loader_boot_ram_init_ok = USE_INTERNAL_LOADER_REGS ? regs_boot_ram_init_ok : boot_ram_init_ok;
    wire        loader_ext_ld_mem_req = USE_INTERNAL_LOADER_REGS ? regs_ext_ld_mem_req : ext_ld_mem_req;
    wire [21:0] loader_ext_ld_mem_addr = USE_INTERNAL_LOADER_REGS ? regs_ext_ld_mem_addr : ext_ld_mem_addr;
    wire        loader_ext_ld_mem_we = USE_INTERNAL_LOADER_REGS ? regs_ext_ld_mem_we : ext_ld_mem_we;
    wire [7:0]  loader_ext_ld_mem_wdata = USE_INTERNAL_LOADER_REGS ? regs_ext_ld_mem_wdata : ext_ld_mem_wdata;

    // ROM promotion DMA wires
    wire        promo_active;
    wire        promo_mem_req;
    wire        promo_mem_accept;
    wire [21:0] promo_mem_addr;
    wire        promo_mem_we;
    wire [7:0]  promo_mem_wdata;
    wire        promo_mem_rvalid;
    wire [7:0]  promo_mem_rdata;

    // Memory client muxing: CPU guest vs boot_bus_adapter
    wire        core_mem_req, core_mem_accept, core_mem_we, core_mem_rvalid;
    wire [21:0] core_mem_addr;
    wire [7:0]  core_mem_wdata, core_mem_rdata;

    wire        boot_mem_req, boot_mem_accept, boot_mem_we, boot_mem_rvalid;
    wire [21:0] boot_mem_addr;
    wire [7:0]  boot_mem_wdata, boot_mem_rdata;

    wire        mem_cpu_req    = boot_overlay ? boot_mem_req   : core_mem_req;
    wire [21:0] mem_cpu_addr   = boot_overlay ? boot_mem_addr  : core_mem_addr;
    wire        mem_cpu_we     = boot_overlay ? boot_mem_we    : core_mem_we;
    wire [7:0]  mem_cpu_wdata  = boot_overlay ? boot_mem_wdata : core_mem_wdata;
    wire        mem_cpu_accept;
    wire        mem_cpu_rvalid;
    wire [7:0]  mem_cpu_rdata;

    assign boot_mem_accept = boot_overlay ? mem_cpu_accept : 1'b0;
    assign core_mem_accept = !boot_overlay ? mem_cpu_accept : 1'b0;
    assign boot_mem_rvalid = boot_overlay ? mem_cpu_rvalid : 1'b0;
    assign core_mem_rvalid = !boot_overlay ? mem_cpu_rvalid : 1'b0;
    assign boot_mem_rdata  = mem_cpu_rdata;
    assign core_mem_rdata  = mem_cpu_rdata;

    wire        disk_rd_req, disk_rd_accept, disk_rd_valid;
    wire [21:0] disk_rd_addr;
    wire        tap_rd_req, tap_rd_accept, tap_rd_valid;
    wire [31:0] tap_rd_offset;
    reg  [18:0] tap_cache_base, tap_cache_addr;
    reg         tap_addr_ready;
    wire        tap_mem_req = tap_rd_req && tap_addr_ready;

    // The player checks the full mounted span and bounds each file offset.
    // Thus an accepted address lies in 080000-0fffff without low-bit wrap.
    // Register the translation ahead of the shared SDRAM request mux.
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            tap_cache_base <= 19'd0;
            tap_cache_addr <= 19'd0;
            tap_addr_ready <= 1'b0;
        end else begin
            if (boot_publish)
                tap_cache_base <= loader_pending_tap_base[18:0];
            if (!tap_rd_req || tap_rd_accept) begin
                tap_addr_ready <= 1'b0;
            end else if (!tap_addr_ready) begin
                tap_cache_addr <= tap_cache_base + tap_rd_offset[18:0];
                tap_addr_ready <= 1'b1;
            end
        end
    end

    // Promotion is exclusive. Only one staged media type can be mounted.
    // Remember each accepted read's owner across quiesce, rewind and abort.
    localparam [2:0] LD_NONE = 3'd0, LD_PROMO = 3'd1,
                     LD_TAP = 3'd2, LD_LOADER = 3'd3, LD_DISK = 3'd4, LD_L2 = 3'd5,
                     LD_SCAN = 3'd6, LD_TILE = 3'd7;
    wire        scan_req, scan_accept, scan_valid;
    wire [21:0] scan_addr;
    wire        l2_rd_req, l2_rd_accept, l2_rd_valid;
    wire [21:0] l2_rd_addr;
    wire tile_req, tile_accept, tile_valid;
    wire [21:0] tile_addr;
    reg  [2:0]  ld_read_owner;
    wire        ld_can_issue = ld_read_owner == LD_NONE;
    wire        select_tap = !promo_active && !boot_overlay && tap_mem_req;
    wire        select_disk = !promo_active && !boot_overlay && !tap_mem_req && disk_rd_req;
    // Boot also renders bank 5. Grant video ahead of bulk loader traffic,
    // retaining promotion exclusivity and the original media priorities.
    wire        select_scan = !promo_active && (boot_overlay || (!tap_mem_req && !disk_rd_req)) && scan_req;
    wire        select_l2 = !scan_req && !promo_active && !boot_overlay && !tap_mem_req && !disk_rd_req && l2_rd_req;
    wire        select_tile = !scan_req && !promo_active && !boot_overlay && !tap_mem_req &&
                              !disk_rd_req && !l2_rd_req && tile_req;
    wire        select_loader = !scan_req && !promo_active && !media_quiesce &&
                                (USE_INTERNAL_LOADER_REGS ? boot_overlay
                                                          : (!tap_mem_req && !disk_rd_req && !l2_rd_req && !tile_req));
    wire        ld_mem_req = ld_can_issue && (promo_active ? promo_mem_req :
                                            (select_tap || select_disk || select_scan || select_l2 || select_tile ||
                                             (select_loader && loader_ext_ld_mem_req)));
    wire [21:0] ld_mem_addr = promo_active ? promo_mem_addr :
                             select_tap ? {3'b001, tap_cache_addr} :
                             select_disk ? disk_rd_addr :
                             select_scan ? scan_addr :
                             select_l2 ? l2_rd_addr :
                             select_tile ? tile_addr : loader_ext_ld_mem_addr;
    wire        ld_mem_we = promo_active ? promo_mem_we : select_loader && loader_ext_ld_mem_we;
    wire [7:0]  ld_mem_wdata = promo_active ? promo_mem_wdata : loader_ext_ld_mem_wdata;
    wire        ld_mem_accept;
    wire        ld_mem_rvalid;
    wire [7:0]  ld_mem_rdata;
    wire [15:0] ld_mem_rdata16;

    assign promo_mem_accept  = ld_can_issue && promo_active && ld_mem_accept;
    assign tap_rd_accept     = ld_can_issue && select_tap && ld_mem_accept;
    assign disk_rd_accept    = ld_can_issue && select_disk && ld_mem_accept;
    assign scan_accept       = ld_can_issue && select_scan && ld_mem_accept;
    assign scan_valid        = ld_mem_rvalid && ld_read_owner == LD_SCAN;
    assign tile_accept       = ld_can_issue && select_tile && ld_mem_accept;
    assign tile_valid        = ld_mem_rvalid && ld_read_owner == LD_TILE;
    assign l2_rd_accept      = ld_can_issue && select_l2 && ld_mem_accept;
    assign ext_ld_mem_accept = ld_can_issue && select_loader && ld_mem_accept;
    assign promo_mem_rvalid  = ld_mem_rvalid && ld_read_owner == LD_PROMO;
    assign tap_rd_valid      = ld_mem_rvalid && ld_read_owner == LD_TAP;
    assign disk_rd_valid     = ld_mem_rvalid && ld_read_owner == LD_DISK;
    assign l2_rd_valid       = ld_mem_rvalid && ld_read_owner == LD_L2;
    assign ext_ld_mem_rvalid = ld_mem_rvalid && ld_read_owner == LD_LOADER;
    assign promo_mem_rdata   = ld_mem_rdata;
    assign ext_ld_mem_rdata  = ld_mem_rdata;

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n)
            ld_read_owner <= LD_NONE;
        else if (ld_mem_rvalid)
            ld_read_owner <= LD_NONE;
        else if (ld_mem_req && ld_mem_accept && !ld_mem_we)
            ld_read_owner <= promo_active ? LD_PROMO : select_tap ? LD_TAP :
                             select_disk ? LD_DISK : select_scan ? LD_SCAN :
                             select_l2 ? LD_L2 : select_tile ? LD_TILE : LD_LOADER;
    end

    // Boot CPU bus & raw SPI bridge wires
    wire        boot_bus_req, boot_bus_io, boot_bus_we, boot_bus_ready;
    wire [15:0] boot_bus_addr;
    wire [7:0]  boot_bus_wdata, boot_bus_rdata;
    wire        spi_bridge_ready;
    wire [7:0]  spi_bridge_rdata;
    wire        loader_regs_ready;
    wire [7:0]  loader_regs_rdata;
    wire        epcs_ready;
    wire [7:0]  epcs_rdata;
    wire        epcs_sim_dclk;
    wire        epcs_sim_sce_n;
    wire        epcs_sim_sdo;
    wire        epcs_sim_oe_n;
    wire        epcs_sim_data0 = 1'b1;

    wire        spi_ctrl_we, spi_ctrl_cs_n, spi_ctrl_fast_clk;
    wire        divmmc_spi_cs_we, divmmc_spi_cs_n, divmmc_spi_tx_start;
    wire [7:0]  divmmc_spi_tx_data;
    wire        spi_tx_start, spi_busy, spi_done;
    wire        spi_cs_n_reg, spi_fast_clk_reg;
    wire [7:0]  spi_tx_data, spi_rx_data;

    // Video, input, audio wires
    localparam [2:0] BOOT_TIMING_ID = 3'd4; // TK90X 60 Hz
    wire        ce_cpu_raw, ce_ula_raw, ce_psg_raw, psg_ce;
    reg         ce_cpu, ce_ula, ce_psg;
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            ce_cpu <= 1'b0;
            ce_ula <= 1'b0;
            ce_psg <= 1'b0;
        end else begin
            ce_cpu <= ce_cpu_raw;
            ce_ula <= ce_ula_raw;
            ce_psg <= ce_psg_raw;
        end
    end
    wire        boot_raster = USE_INTERNAL_LOADER_REGS && boot_overlay;
    wire [2:0]  video_timing_id = boot_raster ? BOOT_TIMING_ID : cfg_timing_id;
    wire        screen_rd_req, screen_rd_bank7, screen_rd_valid;
    wire [12:0] screen_rd_offset;
    wire [7:0]  screen_rd_data;
    wire        core_ula_px_ce, core_ula_hs_n, core_ula_vs_n, core_ula_blank;
    wire [3:0]  core_ula_color;
    wire        core_ula_pal_en;
    wire [7:0]  core_ula_pal_rgb;
    wire [9:0]  core_ula_x;
    wire [8:0]  core_ula_y;

    wire [39:0] key_matrix_n;
    wire [5:0]  joy1, joy2;
    wire        soft_reset_key, recovery_key, tap_play_toggle, tap_rewind;
    wire        vol_up, vol_down, nmi_key, divmmc_nmi_key, turbo_toggle, nmi_done, boot_nmi_frozen;
    reg         live_turbo;
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n)
            live_turbo <= 1'b0;
        else if (boot_publish)
            live_turbo <= loader_pending_turbo;
        else if (!boot_overlay && turbo_toggle)
            live_turbo <= !live_turbo;
    end
    wire [5:0]  snap_7ffd;
    wire [3:0]  snap_1ffd, snap_ay_sel, ay_dbg_sel;
    wire [2:0]  snap_border;
    wire [1:0]  snap_im;
    wire        snap_beeper, snap_mic, snap_psg_en;
    reg  [2:0]  master_vol;
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            master_vol <= 3'd5;
        end else if (boot_publish) begin
            case (loader_pending_vol_preset)
                2'd1:    master_vol <= 3'd4; // 75%
                2'd2:    master_vol <= 3'd3; // 50%
                2'd3:    master_vol <= 3'd2; // 25%
                default: master_vol <= 3'd5; // 100%
            endcase
        end else if (vol_up && master_vol < 3'd5) begin
            master_vol <= master_vol + 3'd1;
        end else if (vol_down && master_vol > 3'd0) begin
            master_vol <= master_vol - 3'd1;
        end
    end
    wire        ear_bit, mic_bit, beeper_bit, mic_out;
    wire        tap_playing, tap_ear_valid, tap_ear_bit;
    wire        ay_req;
    wire [1:0]  ay_op;
    wire [7:0]  ay_wdata, ay_rdata;
    wire        cfg_turbosound_en, cfg_dac_en, cfg_ay_acb, dac_we;
    wire [7:0]  dac_wdata;

    wire        disk_req, disk_we, disk_motor;
    wire [2:0]  disk_reg;
    wire [7:0]  disk_wdata, disk_rdata;
    reg         beta_enabled;
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n)
            beta_enabled <= 1'b0;
        else
            beta_enabled <= guest_reset_n && !boot_overlay && cfg_disk_kind == 2'd2;
    end

    wire        core_uart_req, core_uart_we;
    wire [1:0]  core_uart_reg;
    wire [7:0]  core_uart_wdata, uart_rdata;
    wire        boot_uart_sel = boot_overlay && boot_bus_req && boot_bus_io &&
                                (boot_bus_addr[7:0] == 8'h3b) &&
                                (boot_bus_addr[15:8] == 8'h13 ||
                                 boot_bus_addr[15:8] == 8'h14 ||
                                 boot_bus_addr[15:8] == 8'h15);
    wire [1:0]  boot_uart_reg = boot_bus_addr[10] ? {boot_bus_addr[8], !boot_bus_addr[8]} : 2'd0;
    wire        uart_req   = boot_overlay ? boot_uart_sel : core_uart_req;
    wire        uart_we    = boot_overlay ? boot_bus_we   : core_uart_we;
    wire [1:0]  uart_reg   = boot_overlay ? boot_uart_reg : core_uart_reg;
    wire [7:0]  uart_wdata = boot_overlay ? boot_bus_wdata : core_uart_wdata;

    // Tie off unused future Ticket G / profile metadata wires cleanly
    wire unused_signals = &{
        1'b0, cfg_profile_id, cfg_ram_size_id, cfg_rom_set_id, cfg_vol_preset, cfg_turbo,
        tap_rd_offset[31:19], mic_out,
        disk_motor,
        sd_remount, spi_done,
        epcs_sim_dclk, epcs_sim_sce_n, epcs_sim_sdo, epcs_sim_oe_n
    };

    boot_orchestrator #(
        .ROM_SLOT_BYTES(ROM_SLOT_BYTES)
    ) orchestrator (
        .clk_sys(clk_sys), .rst_n(rst_n),
        .clocks_ready(clocks_ready), .mem_ready(mem_ready), .mem_idle(mem_idle),
        .cpu_quiesced(cpu_quiesced), .media_idle(media_idle),
        .soft_reset_key(soft_reset_key), .recovery_key(recovery_key),
        .nmi_done(nmi_done),
        .pending_profile_id(loader_pending_profile_id),
        .pending_ram_size_id(loader_pending_ram_size_id),
        .pending_timing_id(loader_pending_timing_id),
        .pending_paging_id(loader_pending_paging_id),
        .pending_rom_set_id(loader_pending_rom_set_id),
        .pending_rom_valid_mask(loader_pending_rom_valid_mask),
        .pending_psg_enable(loader_pending_psg_enable),
        .pending_disk_kind(loader_pending_disk_kind),
        .pending_input_map_id(loader_pending_input_map_id),
        .pending_joy1_b_map(loader_pending_joy1_b_map),
        .pending_joy2_b_map(loader_pending_joy2_b_map),
        .pending_turbo(loader_pending_turbo),
        .pending_snap_boot(loader_pending_snap_boot),
        .pending_divmmc_en(loader_pending_divmmc_en),
        .pending_vol_preset(loader_pending_vol_preset),
        .pending_joy1_custom(loader_pending_joy1_custom),
        .boot_commit_valid(loader_boot_commit_valid),
        .boot_stage_ok(loader_boot_stage_ok),
        .boot_ram_init_ok(loader_boot_ram_init_ok),
        .boot_commit_ready(boot_commit_ready),
        .boot_publish(boot_publish), .boot_commit_done(boot_commit_done),
        .boot_error(boot_error), .boot_recovery(boot_recovery),
        .boot_nmi_frozen(boot_nmi_frozen),
        .cfg_valid(cfg_valid), .cfg_profile_id(cfg_profile_id),
        .cfg_ram_size_id(cfg_ram_size_id), .cfg_timing_id(cfg_timing_id),
        .cfg_paging_id(cfg_paging_id), .cfg_rom_set_id(cfg_rom_set_id),
        .cfg_rom_valid_mask(cfg_rom_valid_mask), .cfg_psg_enable(cfg_psg_enable),
        .cfg_disk_kind(cfg_disk_kind), .cfg_input_map_id(cfg_input_map_id),
        .cfg_joy1_b_map(cfg_joy1_b_map), .cfg_joy2_b_map(cfg_joy2_b_map),
        .cfg_turbo(cfg_turbo), .cfg_snap_boot(cfg_snap_boot),
        .cfg_divmmc_en(cfg_divmmc_en),
        .cfg_vol_preset(cfg_vol_preset), .cfg_joy1_custom(cfg_joy1_custom),
        .boot_overlay(boot_overlay), .sd_owner_boot(sd_owner_boot),
        .cpu_reset_n(cpu_reset_n), .guest_reset_n(guest_reset_n),
        .cpu_quiesce(cpu_quiesce), .media_quiesce(media_quiesce),
        .promo_active(promo_active), .promo_mem_req(promo_mem_req),
        .promo_mem_accept(promo_mem_accept), .promo_mem_addr(promo_mem_addr),
        .promo_mem_we(promo_mem_we), .promo_mem_wdata(promo_mem_wdata),
        .promo_mem_rvalid(promo_mem_rvalid), .promo_mem_rdata(promo_mem_rdata)
    );

    boot_bus_adapter #(
        .BOOT_ROM_FILE(BOOT_ROM_FILE),
        .BOOT_ROM_SIZE(BOOT_ROM_SIZE)
    ) boot_adapter (
        .clk_sys(clk_sys), .rst_n(rst_n),
        .boot_overlay(boot_overlay), .mem_ready(mem_ready),
        .boot_bus_req(boot_bus_req), .boot_bus_io(boot_bus_io),
        .boot_bus_we(boot_bus_we), .boot_bus_addr(boot_bus_addr),
        .boot_bus_wdata(boot_bus_wdata),
        .boot_bus_ready(boot_bus_ready), .boot_bus_rdata(boot_bus_rdata),
        .loader_regs_ready(USE_INTERNAL_LOADER_REGS ? loader_regs_ready : 1'b1),
        .loader_regs_rdata(USE_INTERNAL_LOADER_REGS ? loader_regs_rdata : 8'hff),
        .epcs_ready(USE_INTERNAL_LOADER_REGS ? epcs_ready : 1'b1),
        .epcs_rdata(USE_INTERNAL_LOADER_REGS ? epcs_rdata : 8'hff),
        .spi_bridge_ready(spi_bridge_ready), .spi_bridge_rdata(spi_bridge_rdata),
        .uart_rdata(uart_rdata),
        .boot_mem_req(boot_mem_req), .boot_mem_accept(boot_mem_accept),
        .boot_mem_addr(boot_mem_addr), .boot_mem_we(boot_mem_we),
        .boot_mem_wdata(boot_mem_wdata),
        .boot_mem_rvalid(boot_mem_rvalid), .boot_mem_rdata(boot_mem_rdata)
    );

    boot_loader_regs #(
        .CORE_VER_MAJ_MIN(CORE_VER_MAJ_MIN),
        .CORE_VER_PATCH(CORE_VER_PATCH),
        .CORE_GIT_HASH(CORE_GIT_HASH)
    ) loader_regs (
        .clk_sys(clk_sys), .rst_n(rst_n),
        .boot_overlay(boot_overlay), .media_quiesce(media_quiesce),
        .mem_ready(mem_ready), .clocks_ready(clocks_ready),
        .loader_regs_idle(loader_regs_idle),
        .key_matrix_n(key_matrix_n), .joy1(joy1), .joy2(joy2),
        .nmi_key(nmi_key),
        .sd_path_idle(sd_owner_boot && sd_idle),
        .sd_remount(sd_remount), .speaker_level(speaker_level),
        .boot_bus_req(USE_INTERNAL_LOADER_REGS && boot_bus_req),
        .boot_bus_io(boot_bus_io), .boot_bus_we(boot_bus_we),
        .boot_bus_addr(boot_bus_addr), .boot_bus_wdata(boot_bus_wdata),
        .boot_bus_ready(loader_regs_ready), .boot_bus_rdata(loader_regs_rdata),
        .ext_ld_mem_req(regs_ext_ld_mem_req), .ext_ld_mem_accept(ext_ld_mem_accept),
        .ext_ld_mem_addr(regs_ext_ld_mem_addr), .ext_ld_mem_we(regs_ext_ld_mem_we),
        .ext_ld_mem_wdata(regs_ext_ld_mem_wdata),
        .ext_ld_mem_rvalid(ext_ld_mem_rvalid), .ext_ld_mem_rdata(ext_ld_mem_rdata),
        .pending_profile_id(regs_pending_profile_id),
        .pending_ram_size_id(regs_pending_ram_size_id),
        .pending_timing_id(regs_pending_timing_id),
        .pending_paging_id(regs_pending_paging_id),
        .pending_rom_set_id(regs_pending_rom_set_id),
        .pending_rom_valid_mask(regs_pending_rom_valid_mask),
        .pending_psg_enable(regs_pending_psg_enable),
        .pending_disk_kind(regs_pending_disk_kind),
        .pending_input_map_id(regs_pending_input_map_id),
        .pending_joy1_b_map(regs_pending_joy1_b_map),
        .pending_joy2_b_map(regs_pending_joy2_b_map),
        .pending_turbo(regs_pending_turbo),
        .pending_snap_boot(regs_pending_snap_boot),
        .pending_divmmc_en(regs_pending_divmmc_en),
        .pending_vol_preset(regs_pending_vol_preset),
        .pending_joy1_custom(regs_pending_joy1_custom),
        .pending_tap_mounted(regs_pending_tap_mounted),
        .pending_tap_base(regs_pending_tap_base),
        .pending_tap_length(regs_pending_tap_length),
        .boot_commit_valid(regs_boot_commit_valid),
        .boot_stage_ok(regs_boot_stage_ok),
        .boot_ram_init_ok(regs_boot_ram_init_ok),
        .boot_commit_ready(boot_commit_ready), .boot_commit_done(boot_commit_done),
        .boot_error(boot_error), .boot_recovery(boot_recovery),
        .boot_nmi_frozen(boot_nmi_frozen),
        .snap_7ffd(snap_7ffd), .snap_1ffd(snap_1ffd),
        .snap_border(snap_border), .snap_beeper(snap_beeper),
        .snap_mic(snap_mic), .snap_im(snap_im),
        .snap_ay_sel(snap_ay_sel), .snap_psg_en(snap_psg_en),
        .loader_diag_active(regs_loader_diag_active), .loader_diag_code(regs_loader_diag_code)
    );

    epcs_asmi_bridge #(
        .SIM_MODEL(EPCS_SIM_MODEL),
        .PORT_ADDR(8'hf1),
        .PORT_DATA(8'hf8)
    ) epcs_bridge (
        .clk_sys(clk_sys), .rst_n(rst_n),
        .boot_overlay(boot_overlay),
        .boot_bus_req(USE_INTERNAL_LOADER_REGS && boot_bus_req),
        .boot_bus_io(boot_bus_io), .boot_bus_we(boot_bus_we),
        .boot_bus_addr(boot_bus_addr), .boot_bus_wdata(boot_bus_wdata),
        .boot_bus_ready(epcs_ready), .boot_bus_rdata(epcs_rdata),
        .sim_dclk(epcs_sim_dclk), .sim_sce_n(epcs_sim_sce_n),
        .sim_sdo(epcs_sim_sdo), .sim_oe_n(epcs_sim_oe_n),
        .sim_data0(epcs_sim_data0)
    );

    wire        l2_enable, ula_in_picture, ula_next_pic_line, l2_active_px;
    wire [2:0]  l2_active_bank;
    wire [7:0]  l2_scroll_x, l2_scroll_y, ula_draw_x, ula_next_row, l2_pixel;
    wire        up_wr_en, up_rd_req, up_rd_cpu_valid;
    wire [5:0]  up_wr_addr, up_rd_addr;
    wire [7:0]  up_wr_data, up_rd_data;

    mem_subsystem #(.RASTER_CACHE(1'b1)) memory (
        .scan_enable(!media_quiesce),
        .scan_start(core_ula_px_ce && core_ula_x == 10'd0),
        .scan_picture(ula_next_pic_line), .scan_row(ula_next_row),
        .scan_req(scan_req), .scan_addr(scan_addr), .scan_accept(scan_accept),
        .scan_valid(scan_valid), .scan_idle(scan_idle),
        .clk_sys(clk_sys), .rst_n(rst_n),
        .mem_ready(mem_ready), .mem_idle(mem_idle),
        .cpu_mem_req(mem_cpu_req), .cpu_mem_accept(mem_cpu_accept),
        .cpu_mem_addr(mem_cpu_addr), .cpu_mem_we(mem_cpu_we),
        .cpu_mem_wdata(mem_cpu_wdata),
        .cpu_mem_rvalid(mem_cpu_rvalid), .cpu_mem_rdata(mem_cpu_rdata),
        .ld_mem_req(ld_mem_req), .ld_mem_accept(ld_mem_accept),
        .ld_mem_addr(ld_mem_addr), .ld_mem_we(ld_mem_we),
        .ld_mem_wdata(ld_mem_wdata),
        .ld_mem_rvalid(ld_mem_rvalid), .ld_mem_rdata(ld_mem_rdata),
        .ld_mem_rdata16(ld_mem_rdata16),
        .screen_rd_req(screen_rd_req), .screen_rd_bank7(screen_rd_bank7),
        .screen_rd_offset(screen_rd_offset),
        .screen_rd_valid(screen_rd_valid), .screen_rd_data(screen_rd_data),
        .up_wr_en(up_wr_en), .up_wr_addr(up_wr_addr), .up_wr_data(up_wr_data),
        .up_rd_req(up_rd_req), .up_rd_addr(up_rd_addr),
        .up_rd_data(up_rd_data), .up_rd_cpu_valid(up_rd_cpu_valid),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n), .sdram_a(sdram_a), .sdram_ba(sdram_ba),
        .sdram_dqm(sdram_dqm), .sdram_dq(sdram_dq)
    );

    core_subsystem #(
        .OVERLAY_TIMING_ID(USE_INTERNAL_LOADER_REGS ? BOOT_TIMING_ID : 3'd0)
    ) core (
        .clk_sys(clk_sys), .clk_cpu(clk_cpu), .rst_n(rst_n),
        .cpu_reset_n(cpu_reset_n), .guest_reset_n(guest_reset_n),
        .cpu_quiesce(cpu_quiesce), .cpu_quiesced(cpu_quiesced),
        .boot_overlay(boot_overlay), .cfg_valid(cfg_valid),
        .cfg_timing_id(cfg_timing_id), .cfg_paging_id(cfg_paging_id),
        .cfg_rom_valid_mask(cfg_rom_valid_mask), .cfg_psg_enable(cfg_psg_enable),
        .cfg_disk_kind(cfg_disk_kind), .cfg_input_map_id(cfg_input_map_id),
        .cfg_joy1_b_map(cfg_joy1_b_map), .cfg_joy2_b_map(cfg_joy2_b_map),
        .cfg_joy1_custom(cfg_joy1_custom),
        .cfg_turbo(live_turbo), .tap_playing(tap_playing), .cfg_snap_boot(cfg_snap_boot),
        .cfg_divmmc_en(cfg_divmmc_en),
        .nmi_trigger(nmi_key), .divmmc_nmi_trigger(divmmc_nmi_key), .nmi_done(nmi_done),
        .ce_cpu(ce_cpu), .ce_ula(ce_ula), .ce_psg(ce_psg), .psg_ce(psg_ce),
        .mem_ready(mem_ready),
        .cpu_mem_req(core_mem_req), .cpu_mem_accept(core_mem_accept),
        .cpu_mem_addr(core_mem_addr), .cpu_mem_we(core_mem_we),
        .cpu_mem_wdata(core_mem_wdata),
        .cpu_mem_rvalid(core_mem_rvalid), .cpu_mem_rdata(core_mem_rdata),
        .cpu_mem_deadline_miss(cpu_mem_deadline_miss),
        .boot_bus_req(boot_bus_req), .boot_bus_io(boot_bus_io),
        .boot_bus_we(boot_bus_we), .boot_bus_addr(boot_bus_addr),
        .boot_bus_wdata(boot_bus_wdata),
        .boot_bus_ready(boot_bus_ready), .boot_bus_rdata(boot_bus_rdata),
        .screen_rd_req(screen_rd_req), .screen_rd_bank7(screen_rd_bank7),
        .screen_rd_offset(screen_rd_offset),
        .screen_rd_valid(screen_rd_valid), .screen_rd_data(screen_rd_data),
        .up_wr_en(up_wr_en), .up_wr_addr(up_wr_addr), .up_wr_data(up_wr_data),
        .up_rd_req(up_rd_req), .up_rd_addr(up_rd_addr),
        .up_rd_data(up_rd_data), .up_rd_cpu_valid(up_rd_cpu_valid),
        .ula_px_ce(core_ula_px_ce), .ula_color(core_ula_color),
        .ula_pal_en(core_ula_pal_en), .ula_pal_rgb(core_ula_pal_rgb),
        .ula_x(core_ula_x), .ula_y(core_ula_y),
        .ula_hs_n(core_ula_hs_n), .ula_vs_n(core_ula_vs_n), .ula_blank(core_ula_blank),
        .key_matrix_n(key_matrix_n), .joy1(joy1), .joy2(joy2),
        .ear_bit(ear_bit), .mic_bit(mic_bit), .beeper_bit(beeper_bit),
        .ay_req(ay_req), .ay_op(ay_op), .ay_wdata(ay_wdata), .ay_rdata(ay_rdata),
        .ay_dbg_sel(ay_dbg_sel),
        .snap_7ffd(snap_7ffd), .snap_1ffd(snap_1ffd),
        .snap_border(snap_border), .snap_beeper(snap_beeper),
        .snap_mic(snap_mic), .snap_im(snap_im),
        .snap_ay_sel(snap_ay_sel), .snap_psg_en(snap_psg_en),
        .disk_req(disk_req), .disk_we(disk_we), .disk_reg(disk_reg),
        .disk_wdata(disk_wdata), .disk_rdata(beta_enabled ? disk_rdata : 8'hff),
        .disk_motor(disk_motor),
        .uart_req(core_uart_req), .uart_we(core_uart_we), .uart_reg(core_uart_reg),
        .uart_wdata(core_uart_wdata), .uart_rdata(uart_rdata),
        .cfg_turbosound_en(cfg_turbosound_en), .cfg_dac_en(cfg_dac_en),
        .cfg_ay_acb(cfg_ay_acb), .dac_we(dac_we), .dac_wdata(dac_wdata),
        .divmmc_spi_cs_we(divmmc_spi_cs_we), .divmmc_spi_cs_n(divmmc_spi_cs_n),
        .divmmc_spi_tx_start(divmmc_spi_tx_start), .divmmc_spi_tx_data(divmmc_spi_tx_data),
        .divmmc_spi_rdata(spi_rx_data),
        .l2_enable(l2_enable), .l2_active_bank(l2_active_bank),
        .l2_scroll_x(l2_scroll_x), .l2_scroll_y(l2_scroll_y),
        .ula_in_picture(ula_in_picture), .ula_draw_x(ula_draw_x),
        .ula_next_pic_line(ula_next_pic_line), .ula_next_row(ula_next_row),
        .l2_active_px(l2_active_px), .l2_pixel(l2_pixel),
        .tile_pause(media_quiesce), .tile_req(tile_req), .tile_addr(tile_addr),
        .tile_accept(tile_accept), .tile_valid(tile_valid),
        .tile_data(ld_mem_rdata16), .tile_idle(tile_idle)
    );

    layer2_engine layer2 (
        .clk_sys(clk_sys), .rst_n(rst_n),
        .l2_enable(l2_enable && !media_quiesce),
        .l2_active_bank(l2_active_bank),
        .l2_scroll_x(l2_scroll_x), .l2_scroll_y(l2_scroll_y),
        .ula_px_ce(core_ula_px_ce), .ula_line_start(core_ula_x == 10'd0),
        .ula_in_picture(ula_in_picture), .ula_draw_x(ula_draw_x),
        .ula_next_pic_line(ula_next_pic_line), .ula_next_row(ula_next_row),
        .l2_rd_req(l2_rd_req), .l2_rd_accept(l2_rd_accept),
        .l2_rd_addr(l2_rd_addr), .l2_rd_valid(l2_rd_valid),
        .l2_rd_data16(ld_mem_rdata16), .l2_idle(l2_idle),
        .l2_active_px(l2_active_px), .l2_pixel(l2_pixel)
    );

    esp_uart uart (
        .clk_sys(clk_sys), .rst_n(rst_n),
        .req(uart_req), .we(uart_we), .reg_sel(uart_reg),
        .wdata(uart_wdata), .rdata(uart_rdata),
        .rx_in(esp_txd), .tx_out(esp_rxd)
    );

    video_subsystem #(.CLK_SYS_HZ(CLK_SYS_HZ)) video (
        .clk_sys(clk_sys), .rst_n(rst_n),
        .cfg_timing_id(video_timing_id), .cfg_psg_enable(cfg_psg_enable),
        .clocks_ready(clocks_ready),
        .ce_cpu(ce_cpu_raw), .ce_ula(ce_ula_raw), .ce_psg(ce_psg_raw),
        .ula_px_ce(core_ula_px_ce),
        .ula_color(core_ula_color),
        .ula_pal_en(core_ula_pal_en),
        .ula_pal_rgb(core_ula_pal_rgb),
        .ula_x(core_ula_x),
        .ula_y(core_ula_y),
        .ula_hs_n(core_ula_hs_n),
        .ula_vs_n(core_ula_vs_n),
        .ula_blank(core_ula_blank),
        .loader_diag_active(USE_INTERNAL_LOADER_REGS ? regs_loader_diag_active : loader_diag_active),
        .loader_diag_code(USE_INTERNAL_LOADER_REGS ? regs_loader_diag_code : loader_diag_code),
        .clk_vga(clk_vga), .rst_vga_n(rst_vga_n),
        .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b),
        .vga_hs_n(vga_hs_n), .vga_vs_n(vga_vs_n), .vga_blank(vga_blank)
    );

    input_subsystem #(.CLK_SYS_HZ(CLK_SYS_HZ)) input_io (
        .clk_sys(clk_sys), .rst_n(rst_n),
        .ps2_clk(ps2_clk), .ps2_data(ps2_data),
        .joy1_n(joy1_n), .joy2_n(joy2_n),
        .key_matrix_n(key_matrix_n), .joy1(joy1), .joy2(joy2),
        .soft_reset_key(soft_reset_key), .recovery_key(recovery_key),
        .tap_play_toggle(tap_play_toggle), .tap_rewind(tap_rewind),
        .vol_up(vol_up), .vol_down(vol_down), .nmi_key(nmi_key),
        .divmmc_nmi_key(divmmc_nmi_key), .turbo_toggle(turbo_toggle)
    );

    beta_disk disk (
        .clk_sys(clk_sys), .rst_n(rst_n), .ce_cpu(ce_cpu),
        .enabled(beta_enabled), .media_quiesce(media_quiesce),
        .disk_req(disk_req), .disk_we(disk_we), .disk_reg(disk_reg),
        .disk_wdata(disk_wdata), .disk_rdata(disk_rdata),
        .rd_req(disk_rd_req), .rd_addr(disk_rd_addr), .rd_accept(disk_rd_accept),
        .rd_valid(disk_rd_valid), .rd_data(ld_mem_rdata), .idle(disk_idle)
    );

    reg tap_mount_update_r;
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n)
            tap_mount_update_r <= 1'b0;
        else
            tap_mount_update_r <= boot_publish;
    end

    // Publish the mount while guest reset and media quiesce are asserted.
    tap_player tape (
        .clk_sys(clk_sys), .rst_n(rst_n), .guest_reset_n(guest_reset_n),
        .boot_overlay(boot_overlay), .media_quiesce(media_quiesce),
        .ce_cpu(ce_cpu), .cfg_timing_id(cfg_timing_id),
        .tap_mount_update(tap_mount_update_r),
        .tap_mounted(loader_pending_tap_mounted && loader_pending_disk_kind != 2'd2),
        .tap_base(loader_pending_tap_base), .tap_length(loader_pending_tap_length),
        .tap_rd_req(tap_rd_req), .tap_rd_offset(tap_rd_offset),
        .tap_rd_accept(tap_rd_accept), .tap_rd_valid(tap_rd_valid), .tap_rd_data(ld_mem_rdata),
        .tap_play_toggle(tap_play_toggle), .tap_rewind(tap_rewind),
        .tap_playing(tap_playing), .tap_ear_valid(tap_ear_valid),
        .tap_ear_bit(tap_ear_bit), .tap_idle(tap_idle)
    );

    wire [5:0] guest_audio_l, guest_audio_r;
    assign audio_l = boot_raster ? {speaker_level, 5'd0} : guest_audio_l;
    assign audio_r = boot_raster ? {speaker_level, 5'd0} : guest_audio_r;

    audio_subsystem audio (
        .clk_sys(clk_sys), .rst_n(rst_n),
        .guest_reset_n(guest_reset_n), .cfg_psg_enable(cfg_psg_enable),
        .cfg_turbosound_en(cfg_turbosound_en), .cfg_dac_en(cfg_dac_en),
        .cfg_ay_acb(cfg_ay_acb), .cfg_volume(master_vol),
        .ce_psg(psg_ce), .ay_req(ay_req), .ay_op(ay_op),
        .ay_wdata(ay_wdata), .ay_rdata(ay_rdata),
        .dac_we(dac_we), .dac_wdata(dac_wdata),
        .beeper_bit(beeper_bit), .mic_bit(mic_bit),
        .mic_record(1'b0), .mic_out(mic_out),
        .ear_idle_bit(1'b1), .tap_ear_valid(tap_ear_valid), .tap_ear_bit(tap_ear_bit),
        .ear_bit(ear_bit), .audio_l(guest_audio_l), .audio_r(guest_audio_r),
        .ay_dbg_sel(ay_dbg_sel)
    );

    boot_spi_bridge #(
        .PORT_CTRL(8'hf2),
        .PORT_DATA(8'hf3)
    ) spi_bridge (
        .rst_n(rst_n),
        .boot_overlay(boot_overlay),
        .sd_owner_boot(sd_owner_boot),
        .media_quiesce(media_quiesce),
        .boot_bus_req(boot_bus_req),
        .boot_bus_io(boot_bus_io),
        .boot_bus_we(boot_bus_we),
        .boot_bus_addr(boot_bus_addr),
        .boot_bus_wdata(boot_bus_wdata),
        .boot_bus_ready(spi_bridge_ready),
        .boot_bus_rdata(spi_bridge_rdata),
        .ctrl_we(spi_ctrl_we),
        .ctrl_cs_n(spi_ctrl_cs_n),
        .ctrl_fast_clk(spi_ctrl_fast_clk),
        .tx_start(spi_tx_start),
        .tx_data(spi_tx_data),
        .rx_data(spi_rx_data),
        .busy(spi_busy),
        .cs_n_reg(spi_cs_n_reg),
        .fast_clk_reg(spi_fast_clk_reg)
    );

    wire divmmc_spi_owner = !boot_overlay && guest_reset_n && cfg_divmmc_en;

    raw_spi_master sd_spi (
        .clk_sys(clk_sys),
        .rst_n(rst_n),
        .quiesce(media_quiesce),
        .ctrl_we(divmmc_spi_owner ? divmmc_spi_cs_we : spi_ctrl_we),
        .ctrl_cs_n(divmmc_spi_owner ? divmmc_spi_cs_n : spi_ctrl_cs_n),
        .ctrl_fast_clk(divmmc_spi_owner ? 1'b1 : spi_ctrl_fast_clk),
        .tx_start(divmmc_spi_owner ? divmmc_spi_tx_start : spi_tx_start),
        .tx_data(divmmc_spi_owner ? divmmc_spi_tx_data : spi_tx_data),
        .rx_data(spi_rx_data),
        .busy(spi_busy),
        .done(spi_done),
        .idle(sd_idle),
        .cs_n_reg(spi_cs_n_reg),
        .fast_clk_reg(spi_fast_clk_reg),
        .spi_cs_n(sd_cs_n),
        .spi_sck(sd_sck),
        .spi_mosi(sd_mosi),
        .spi_miso(sd_miso)
    );
endmodule
