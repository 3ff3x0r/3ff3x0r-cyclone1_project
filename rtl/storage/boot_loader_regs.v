module boot_loader_regs #(
    parameter [7:0]  CORE_VER_MAJ_MIN = 8'h08,
    parameter [7:0]  CORE_VER_PATCH   = 8'd0,
    parameter [27:0] CORE_GIT_HASH    = 28'h0000000
) (
    input  wire        clk_sys,
    input  wire        rst_n,
    input  wire        boot_overlay,
    input  wire        media_quiesce,
    input  wire        mem_ready,
    input  wire        clocks_ready,
    output wire        loader_regs_idle,
    input  wire [39:0] key_matrix_n,
    input  wire [5:0]  joy1,
    input  wire [5:0]  joy2,
    input  wire        nmi_key,
    input  wire        sd_path_idle,
    output reg         sd_remount,
    output reg         speaker_level,

    input  wire        boot_bus_req,
    input  wire        boot_bus_io,
    input  wire        boot_bus_we,
    input  wire [15:0] boot_bus_addr,
    input  wire [7:0]  boot_bus_wdata,
    output wire        boot_bus_ready,
    output reg  [7:0]  boot_bus_rdata,

    output wire        ext_ld_mem_req,
    input  wire        ext_ld_mem_accept,
    output wire [21:0] ext_ld_mem_addr,
    output wire        ext_ld_mem_we,
    output wire [7:0]  ext_ld_mem_wdata,
    input  wire        ext_ld_mem_rvalid,
    input  wire [7:0]  ext_ld_mem_rdata,

    output reg  [3:0]  pending_profile_id,
    output reg  [1:0]  pending_ram_size_id,
    output reg  [2:0]  pending_timing_id,
    output reg  [2:0]  pending_paging_id,
    output reg  [15:0] pending_rom_set_id,
    output reg  [3:0]  pending_rom_valid_mask,
    output reg         pending_psg_enable,
    output reg  [1:0]  pending_disk_kind,
    output reg  [1:0]  pending_input_map_id,
    output reg  [1:0]  pending_joy1_b_map,
    output reg  [1:0]  pending_joy2_b_map,
    output reg         pending_turbo,
    output reg         pending_snap_boot,
    output reg         pending_divmmc_en,
    output reg  [1:0]  pending_vol_preset,
    output reg  [35:0] pending_joy1_custom,
    output wire        pending_tap_mounted,
    output wire [21:0] pending_tap_base,
    output wire [31:0] pending_tap_length,

    input  wire        boot_recovery,
    input  wire        boot_nmi_frozen,
    input  wire [5:0]  snap_7ffd,
    input  wire [3:0]  snap_1ffd,
    input  wire [2:0]  snap_border,
    input  wire        snap_beeper,
    input  wire        snap_mic,
    input  wire [1:0]  snap_im,
    input  wire [3:0]  snap_ay_sel,
    input  wire        snap_psg_en,
    output wire        boot_commit_valid,
    input  wire        boot_commit_ready,
    output reg         boot_stage_ok,
    output reg         boot_ram_init_ok,
    input  wire        boot_commit_done,
    input  wire [7:0]  boot_error,
    output wire        loader_diag_active,
    output reg  [7:0]  loader_diag_code
);
    localparam [7:0] PORT_ADDR0 = 8'hd6, PORT_ADDR1 = 8'hd7,
        PORT_ADDR2 = 8'hd8, PORT_DATA = 8'hd9, PORT_CONFIG = 8'hda,
        PORT_PROFILE = 8'hdb, PORT_OPTIONS = 8'hdc, PORT_DIAG = 8'hdd,
        PORT_COMMIT = 8'hde, PORT_KEYS = 8'he0,
        PORT_JOY1 = 8'he8, PORT_JOY2 = 8'he9,
        PORT_TAP0 = 8'hea, PORT_TAP1 = 8'heb, PORT_TAP2 = 8'hec,
        PORT_JOY2_B = 8'hed, PORT_ROM0 = 8'hee, PORT_ROM1 = 8'hef,
        PORT_TOOLS = 8'hf0, PORT_SNAP_7FFD = 8'hf4, PORT_SNAP_1FFD = 8'hf5,
        PORT_SNAP_STAT = 8'hf6, PORT_SNAP_AY = 8'hf7,
        PORT_VER_MAJ = 8'hf9, PORT_VER_PATCH = 8'hfa,
        PORT_JOY_IDX = 8'hfb, PORT_JOY_KEY = 8'hfc,
        PORT_VER_HASH = 8'hfd;
    localparam [1:0] DMA_IDLE = 2'd0, DMA_READ_WAIT = 2'd1, DMA_READ_DRAIN = 2'd2;

    reg [21:0] dma_addr;
    reg [23:0] tape_bytes;
    reg [1:0] dma_state;
    reg commit_pending, commit_accepted, commit_done_latched;
    reg f8_boot_latched;
    reg [2:0] joy_map_idx;
    reg [1:0] ver_hash_idx;

    // Z80 immediate and block I/O instructions vary the high address byte.
    wire [7:0] port_number = boot_bus_addr[7:0];
    wire unused_high_addr = &{1'b0, boot_bus_addr[15:8]};
    reg is_reg_port_r;
    reg is_dma_port_r;
    wire selected = rst_n && boot_overlay && boot_bus_req && boot_bus_io &&
                    is_reg_port_r;
    wire dma_selected = rst_n && boot_overlay && boot_bus_req && boot_bus_io &&
                        is_dma_port_r;
    wire dma_cpu_read = dma_selected && !boot_bus_we;
    wire dma_mem_take = ext_ld_mem_req && ext_ld_mem_accept;
    wire dma_write_take = dma_mem_take && boot_bus_we;
    wire dma_read_take = dma_state == DMA_READ_WAIT && dma_cpu_read && ext_ld_mem_rvalid;
    // Retire unaccepted CPU accesses so quiesce can reach a bus boundary.
    wire dma_skip = media_quiesce && dma_state == DMA_IDLE;
    wire register_write = selected && boot_bus_we;
    wire descriptor_locked = commit_pending || commit_accepted;

    assign ext_ld_mem_req = dma_selected && dma_state == DMA_IDLE && mem_ready && !media_quiesce;
    assign ext_ld_mem_addr = dma_addr;
    assign ext_ld_mem_we = ext_ld_mem_req && boot_bus_we;
    assign ext_ld_mem_wdata = boot_bus_wdata;
    assign loader_regs_idle = !ext_ld_mem_req && dma_state == DMA_IDLE;
    assign boot_bus_ready = selected &&
        (!is_dma_port_r || dma_write_take || dma_read_take || dma_skip);

    // Check all three bytes before narrowing to the 512 KiB media cache.
    assign pending_tap_mounted = tape_bytes != 0 && tape_bytes <= 24'h080000;
    assign pending_tap_base = pending_tap_mounted ? 22'h080000 : 22'd0;
    assign pending_tap_length = pending_tap_mounted ? {8'd0, tape_bytes} : 32'd0;
    assign boot_commit_valid = rst_n && boot_overlay && commit_pending;
    assign loader_diag_active = |loader_diag_code;

    reg [7:0] reg_rdata_c, reg_rdata_r;
    always @* begin
        reg_rdata_c = 8'hff;
        case (port_number)
            PORT_ADDR0: reg_rdata_c = dma_addr[7:0];
            PORT_ADDR1: reg_rdata_c = dma_addr[15:8];
            PORT_ADDR2: reg_rdata_c = {2'b00, dma_addr[21:16]};
            PORT_CONFIG: reg_rdata_c = {boot_recovery, commit_done_latched,
                                        boot_commit_ready, mem_ready, clocks_ready, 3'b000};
            PORT_PROFILE: reg_rdata_c = boot_error;
            PORT_OPTIONS: reg_rdata_c = loader_diag_code;
            PORT_DIAG, PORT_COMMIT: reg_rdata_c = 8'h00;
            PORT_JOY1: reg_rdata_c = {2'd0, joy1};
            PORT_JOY2: reg_rdata_c = {2'd0, joy2};
            PORT_TAP0: reg_rdata_c = tape_bytes[7:0];
            PORT_TAP1: reg_rdata_c = tape_bytes[15:8];
            PORT_TAP2: reg_rdata_c = tape_bytes[23:16];
            PORT_JOY2_B: reg_rdata_c = {pending_vol_preset, pending_divmmc_en,
                                        pending_snap_boot, 1'b0,
                                        pending_turbo, pending_joy2_b_map};
            PORT_ROM0: reg_rdata_c = pending_rom_set_id[7:0];
            PORT_ROM1: reg_rdata_c = pending_rom_set_id[15:8];
            PORT_TOOLS: reg_rdata_c = {5'd0, f8_boot_latched, sd_path_idle, speaker_level};
            PORT_SNAP_7FFD: reg_rdata_c = {2'd0, snap_7ffd};
            PORT_SNAP_1FFD: reg_rdata_c = {4'd0, snap_1ffd};
            PORT_SNAP_STAT: reg_rdata_c = {snap_im, boot_nmi_frozen, snap_mic,
                                           snap_beeper, snap_border};
            PORT_SNAP_AY:   reg_rdata_c = {3'd0, snap_psg_en, snap_ay_sel};
            PORT_VER_MAJ:   reg_rdata_c = CORE_VER_MAJ_MIN;
            PORT_VER_PATCH: reg_rdata_c = CORE_VER_PATCH;
            PORT_VER_HASH: begin
                case (ver_hash_idx)
                    2'd0: reg_rdata_c = {4'd0, CORE_GIT_HASH[27:24]};
                    2'd1: reg_rdata_c = CORE_GIT_HASH[23:16];
                    2'd2: reg_rdata_c = CORE_GIT_HASH[15:8];
                    2'd3: reg_rdata_c = CORE_GIT_HASH[7:0];
                endcase
            end
            PORT_JOY_IDX:   reg_rdata_c = {5'd0, joy_map_idx};
            PORT_JOY_KEY: begin
                case (joy_map_idx)
                    3'd0:    reg_rdata_c = {2'd0, pending_joy1_custom[5:0]};
                    3'd1:    reg_rdata_c = {2'd0, pending_joy1_custom[11:6]};
                    3'd2:    reg_rdata_c = {2'd0, pending_joy1_custom[17:12]};
                    3'd3:    reg_rdata_c = {2'd0, pending_joy1_custom[23:18]};
                    3'd4:    reg_rdata_c = {2'd0, pending_joy1_custom[29:24]};
                    3'd5:    reg_rdata_c = {2'd0, pending_joy1_custom[35:30]};
                    default: reg_rdata_c = 8'h3f;
                endcase
            end
            8'he0: reg_rdata_c = {3'd0, ~key_matrix_n[4:0]};
            8'he1: reg_rdata_c = {3'd0, ~key_matrix_n[9:5]};
            8'he2: reg_rdata_c = {3'd0, ~key_matrix_n[14:10]};
            8'he3: reg_rdata_c = {3'd0, ~key_matrix_n[19:15]};
            8'he4: reg_rdata_c = {3'd0, ~key_matrix_n[24:20]};
            8'he5: reg_rdata_c = {3'd0, ~key_matrix_n[29:25]};
            8'he6: reg_rdata_c = {3'd0, ~key_matrix_n[34:30]};
            8'he7: reg_rdata_c = {3'd0, ~key_matrix_n[39:35]};
            default: ;
        endcase
    end

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            reg_rdata_r   <= 8'hff;
            is_dma_port_r <= 1'b0;
            is_reg_port_r <= 1'b0;
        end else begin
            reg_rdata_r   <= reg_rdata_c;
            is_dma_port_r <= (port_number == PORT_DATA);
            is_reg_port_r <= ((port_number >= PORT_ADDR0 && port_number <= PORT_COMMIT) ||
                              (port_number >= PORT_KEYS && port_number <= PORT_TOOLS) ||
                              (port_number >= PORT_SNAP_7FFD && port_number <= PORT_SNAP_AY) ||
                              (port_number >= PORT_VER_MAJ && port_number <= PORT_VER_HASH));
        end
    end

    always @* begin
        boot_bus_rdata = 8'hff;
        if (selected && !boot_bus_we) begin
            if (is_dma_port_r)
                boot_bus_rdata = dma_read_take ? ext_ld_mem_rdata : 8'hff;
            else
                boot_bus_rdata = reg_rdata_r;
        end
    end

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            dma_addr <= 22'd0;
            dma_state <= DMA_IDLE;
            pending_profile_id <= 4'd0;
            pending_ram_size_id <= 2'd0;
            pending_timing_id <= 3'd0;
            pending_paging_id <= 3'd0;
            pending_rom_valid_mask <= 4'd0;
            pending_psg_enable <= 1'b0;
            pending_disk_kind <= 2'd0;
            pending_input_map_id <= 2'd0;
            pending_joy1_b_map <= 2'd0;
            pending_joy2_b_map <= 2'd0;
            pending_turbo <= 1'b0;
            pending_snap_boot <= 1'b0;
            pending_divmmc_en <= 1'b0;
            pending_vol_preset <= 2'd0;
            pending_joy1_custom <= 36'hfffffffff;
            pending_rom_set_id <= 16'h0001;
            tape_bytes <= 24'd0;
            speaker_level <= 1'b0;
            sd_remount <= 1'b0;
            f8_boot_latched <= 1'b0;
            joy_map_idx <= 3'd0;
            ver_hash_idx <= 2'd0;
            boot_stage_ok <= 1'b0;
            boot_ram_init_ok <= 1'b0;
            commit_pending <= 1'b0;
            commit_accepted <= 1'b0;
            commit_done_latched <= 1'b0;
            loader_diag_code <= 8'd0;
        end else begin
            sd_remount <= 1'b0;
            if (!boot_overlay) begin
                speaker_level <= 1'b0;
                f8_boot_latched <= 1'b0;
            end else if (nmi_key) begin
                f8_boot_latched <= 1'b1;
            end
            case (dma_state)
                DMA_IDLE: if (dma_mem_take && !boot_bus_we) dma_state <= DMA_READ_WAIT;
                DMA_READ_WAIT: begin
                    if (ext_ld_mem_rvalid)
                        dma_state <= DMA_IDLE;
                    else if (!dma_cpu_read)
                        dma_state <= DMA_READ_DRAIN;
                end
                DMA_READ_DRAIN: if (ext_ld_mem_rvalid) dma_state <= DMA_IDLE;
                default: dma_state <= DMA_IDLE;
            endcase

            if (dma_write_take || dma_read_take)
                dma_addr <= dma_addr + 22'd1;

            // An accepted commit keeps its descriptor even if the overlay goes away.
            if (boot_commit_done) begin
                commit_done_latched <= 1'b1;
                commit_accepted <= 1'b0;
            end else if (boot_commit_valid && boot_commit_ready) begin
                commit_accepted <= 1'b1;
            end
            if (boot_commit_done || !boot_overlay)
                commit_pending <= 1'b0;

            if (register_write) begin
                case (port_number)
                    PORT_ADDR0: dma_addr[7:0] <= boot_bus_wdata;
                    PORT_ADDR1: dma_addr[15:8] <= boot_bus_wdata;
                    PORT_ADDR2: dma_addr[21:16] <= boot_bus_wdata[5:0];
                    PORT_CONFIG: if (!descriptor_locked)
                        {pending_ram_size_id, pending_timing_id, pending_paging_id} <= boot_bus_wdata;
                    PORT_PROFILE: if (!descriptor_locked)
                        {pending_profile_id, pending_rom_valid_mask} <= boot_bus_wdata;
                    PORT_OPTIONS: if (!descriptor_locked)
                        {pending_psg_enable, pending_disk_kind, pending_input_map_id,
                         pending_joy1_b_map} <= boot_bus_wdata[7:1];
                    PORT_DIAG: loader_diag_code <= boot_bus_wdata;
                    PORT_TAP0: if (!descriptor_locked) tape_bytes[7:0] <= boot_bus_wdata;
                    PORT_TAP1: if (!descriptor_locked) tape_bytes[15:8] <= boot_bus_wdata;
                    PORT_TAP2: if (!descriptor_locked) tape_bytes[23:16] <= boot_bus_wdata;
                    PORT_JOY2_B: if (!descriptor_locked) begin
                        pending_vol_preset <= boot_bus_wdata[7:6];
                        pending_divmmc_en  <= boot_bus_wdata[5];
                        pending_snap_boot  <= boot_bus_wdata[4];
                        pending_turbo      <= boot_bus_wdata[2];
                        pending_joy2_b_map <= boot_bus_wdata[1:0];
                    end
                    PORT_ROM0: if (!descriptor_locked) pending_rom_set_id[7:0] <= boot_bus_wdata;
                    PORT_ROM1: if (!descriptor_locked) pending_rom_set_id[15:8] <= boot_bus_wdata;
                    PORT_TOOLS: begin
                        speaker_level <= boot_bus_wdata[0];
                        sd_remount <= boot_bus_wdata[1] && sd_path_idle && !media_quiesce;
                    end
                    PORT_SNAP_STAT: f8_boot_latched <= 1'b0;
                    PORT_VER_HASH: ver_hash_idx <= boot_bus_wdata[1:0];
                    PORT_JOY_IDX: if (!descriptor_locked) joy_map_idx <= boot_bus_wdata[2:0];
                    PORT_JOY_KEY: if (!descriptor_locked) begin
                        case (joy_map_idx)
                            3'd0: pending_joy1_custom[5:0]   <= boot_bus_wdata[5:0];
                            3'd1: pending_joy1_custom[11:6]  <= boot_bus_wdata[5:0];
                            3'd2: pending_joy1_custom[17:12] <= boot_bus_wdata[5:0];
                            3'd3: pending_joy1_custom[23:18] <= boot_bus_wdata[5:0];
                            3'd4: pending_joy1_custom[29:24] <= boot_bus_wdata[5:0];
                            3'd5: pending_joy1_custom[35:30] <= boot_bus_wdata[5:0];
                            default: ;
                        endcase
                    end
                    PORT_COMMIT: if (!descriptor_locked) begin
                        boot_stage_ok <= boot_bus_wdata[1];
                        boot_ram_init_ok <= boot_bus_wdata[2];
                        if (boot_bus_wdata[0]) begin
                            commit_pending <= 1'b1;
                            commit_done_latched <= 1'b0;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end
endmodule
