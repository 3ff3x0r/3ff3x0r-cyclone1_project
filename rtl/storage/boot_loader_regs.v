module boot_loader_regs (
    input  wire        clk_sys,
    input  wire        rst_n,
    input  wire        boot_overlay,
    input  wire        media_quiesce,
    input  wire        mem_ready,
    input  wire        clocks_ready,
    output wire        loader_regs_idle,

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
    output wire [15:0] pending_rom_set_id,
    output reg  [3:0]  pending_rom_valid_mask,
    output reg         pending_psg_enable,
    output reg  [1:0]  pending_disk_kind,
    output reg  [1:0]  pending_input_map_id,
    output reg  [1:0]  pending_joy1_b_map,
    output wire [1:0]  pending_joy2_b_map,
    output wire        pending_tap_mounted,
    output wire [21:0] pending_tap_base,
    output wire [31:0] pending_tap_length,

    input  wire        boot_recovery,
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
        PORT_COMMIT = 8'hde;
    localparam [1:0] DMA_IDLE = 2'd0, DMA_READ_WAIT = 2'd1, DMA_READ_DRAIN = 2'd2;

    reg [21:0] dma_addr;
    reg [1:0] dma_state;
    reg commit_pending, commit_accepted, commit_done_latched;

    // Z80 immediate and block I/O instructions vary the high address byte.
    wire [7:0] port_number = boot_bus_addr[7:0];
    wire unused_high_addr = &{1'b0, boot_bus_addr[15:8]};
    wire selected = rst_n && boot_overlay && boot_bus_req && boot_bus_io &&
                    port_number >= PORT_ADDR0 && port_number <= PORT_COMMIT;
    wire dma_selected = selected && port_number == PORT_DATA;
    wire dma_cpu_read = dma_selected && !boot_bus_we;
    wire dma_mem_take = ext_ld_mem_req && ext_ld_mem_accept;
    wire dma_write_take = dma_mem_take && boot_bus_we;
    wire dma_read_take = dma_state == DMA_READ_WAIT && dma_cpu_read && ext_ld_mem_rvalid;
    // Retire unaccepted CPU accesses so quiesce can reach a bus boundary.
    wire dma_skip = media_quiesce && dma_state == DMA_IDLE;
    wire register_write = boot_bus_ready && boot_bus_we;
    wire descriptor_locked = commit_pending || commit_accepted;

    assign ext_ld_mem_req = dma_selected && dma_state == DMA_IDLE && mem_ready && !media_quiesce;
    assign ext_ld_mem_addr = dma_addr;
    assign ext_ld_mem_we = ext_ld_mem_req && boot_bus_we;
    assign ext_ld_mem_wdata = boot_bus_wdata;
    assign loader_regs_idle = !ext_ld_mem_req && dma_state == DMA_IDLE;
    assign boot_bus_ready = selected &&
        (port_number != PORT_DATA || dma_write_take || dma_read_take || dma_skip);

    assign pending_rom_set_id = 16'h0001;
    assign pending_joy2_b_map = 2'd0;
    assign pending_tap_mounted = 1'b0;
    assign pending_tap_base = 22'd0;
    assign pending_tap_length = 32'd0;
    assign boot_commit_valid = rst_n && boot_overlay && commit_pending;
    assign loader_diag_active = |loader_diag_code;

    always @* begin
        boot_bus_rdata = 8'hff;
        if (selected && !boot_bus_we) begin
            case (port_number)
                PORT_ADDR0: boot_bus_rdata = dma_addr[7:0];
                PORT_ADDR1: boot_bus_rdata = dma_addr[15:8];
                PORT_ADDR2: boot_bus_rdata = {2'b00, dma_addr[21:16]};
                PORT_DATA: if (dma_read_take) boot_bus_rdata = ext_ld_mem_rdata;
                PORT_CONFIG: boot_bus_rdata = {boot_recovery, commit_done_latched,
                                               boot_commit_ready, mem_ready, clocks_ready, 3'b000};
                PORT_PROFILE: boot_bus_rdata = boot_error;
                PORT_OPTIONS: boot_bus_rdata = loader_diag_code;
                PORT_DIAG, PORT_COMMIT: boot_bus_rdata = 8'h00;
                default: ;
            endcase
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
            boot_stage_ok <= 1'b0;
            boot_ram_init_ok <= 1'b0;
            commit_pending <= 1'b0;
            commit_accepted <= 1'b0;
            commit_done_latched <= 1'b0;
            loader_diag_code <= 8'd0;
        end else begin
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
