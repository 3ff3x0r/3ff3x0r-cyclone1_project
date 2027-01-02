module core_subsystem #(
    parameter [2:0] OVERLAY_TIMING_ID = 3'd0
) (
    input  wire        clk_sys,
    input  wire        clk_cpu,
    input  wire        rst_n,
    input  wire        cpu_reset_n,
    input  wire        guest_reset_n,
    input  wire        cpu_quiesce,
    output wire        cpu_quiesced,
    input  wire        boot_overlay,
    input  wire        cfg_valid,
    input  wire [2:0]  cfg_timing_id,
    input  wire [2:0]  cfg_paging_id,
    input  wire [3:0]  cfg_rom_valid_mask,
    input  wire        cfg_psg_enable,
    input  wire [1:0]  cfg_disk_kind,
    input  wire [1:0]  cfg_input_map_id,
    input  wire [1:0]  cfg_joy1_b_map,
    input  wire [1:0]  cfg_joy2_b_map,
    input  wire [35:0] cfg_joy1_custom,
    input  wire        cfg_turbo,
    input  wire        tap_playing,
    input  wire        cfg_snap_boot,
    input  wire        cfg_divmmc_en,
    input  wire        nmi_trigger,
    input  wire        divmmc_nmi_trigger,
    output reg         nmi_done,
    input  wire        ce_cpu,
    input  wire        ce_ula,
    input  wire        ce_psg,
    output wire        psg_ce,

    input  wire        mem_ready,
    output wire        cpu_mem_req,
    input  wire        cpu_mem_accept,
    output wire [21:0] cpu_mem_addr,
    output wire        cpu_mem_we,
    output wire [7:0]  cpu_mem_wdata,
    input  wire        cpu_mem_rvalid,
    input  wire [7:0]  cpu_mem_rdata,
    output reg         cpu_mem_deadline_miss,

    output wire        boot_bus_req,
    output wire        boot_bus_io,
    output wire        boot_bus_we,
    output wire [15:0] boot_bus_addr,
    output wire [7:0]  boot_bus_wdata,
    input  wire        boot_bus_ready,
    input  wire [7:0]  boot_bus_rdata,

    output wire        screen_rd_req,
    output wire        screen_rd_bank7,
    output wire [12:0] screen_rd_offset,
    input  wire        screen_rd_valid,
    input  wire [7:0]  screen_rd_data,
    output wire        up_wr_en,
    output wire [5:0]  up_wr_addr,
    output wire [7:0]  up_wr_data,
    output wire        up_rd_req,
    output wire [5:0]  up_rd_addr,
    input  wire [7:0]  up_rd_data,
    input  wire        up_rd_cpu_valid,
    output wire        ula_px_ce,
    output wire [3:0]  ula_color,
    output wire        ula_pal_en,
    output wire [8:0]  ula_pal_rgb,
    output wire [9:0]  ula_x,
    output wire [8:0]  ula_y,
    output wire        ula_hs_n,
    output wire        ula_vs_n,
    output wire        ula_blank,

    input  wire [39:0] key_matrix_n,
    input  wire [5:0]  joy1,
    input  wire [5:0]  joy2,
    input  wire        ear_bit,
    output wire        mic_bit,
    output wire        beeper_bit,
    output wire        ay_req,
    output reg  [1:0]  ay_op,
    output reg  [7:0]  ay_wdata,
    input  wire [7:0]  ay_rdata,
    input  wire [3:0]  ay_dbg_sel,

    output reg  [5:0]  snap_7ffd,
    output reg  [3:0]  snap_1ffd,
    output reg  [2:0]  snap_border,
    output reg         snap_beeper,
    output reg         snap_mic,
    output reg  [1:0]  snap_im,
    output reg  [3:0]  snap_ay_sel,
    output reg         snap_psg_en,

    output wire        disk_req,
    output wire        disk_we,
    output wire [2:0]  disk_reg,
    output wire [7:0]  disk_wdata,
    input  wire [7:0]  disk_rdata,
    output wire        disk_motor,

    output wire        uart_req,
    output wire        uart_we,
    output wire [1:0]  uart_reg,
    output wire [7:0]  uart_wdata,
    input  wire [7:0]  uart_rdata,

    output wire        cfg_turbosound_en,
    output wire        cfg_dac_en,
    output wire        cfg_ay_acb,
    output reg         dac_we,
    output reg  [7:0]  dac_wdata,

    output reg         divmmc_spi_cs_we,
    output reg         divmmc_spi_cs_n,
    output reg         divmmc_spi_tx_start,
    output reg  [7:0]  divmmc_spi_tx_data,
    input  wire [7:0]  divmmc_spi_rdata,

    output wire        l2_enable,
    output wire [2:0]  l2_active_bank,
    output wire [7:0]  l2_scroll_x,
    output wire [7:0]  l2_scroll_y,
    output wire        ula_in_picture,
    output wire [7:0]  ula_draw_x,
    output wire        ula_next_pic_line,
    output wire [7:0]  ula_next_row,
    input  wire        l2_active_px,
    input  wire [7:0]  l2_pixel,
    input  wire        tile_pause,
    output wire        tile_req,
    output wire [21:0] tile_addr,
    input  wire        tile_accept,
    input  wire        tile_valid,
    input  wire [15:0] tile_data,
    output wire        tile_idle
);
    wire cpu_run = cpu_reset_n && (boot_overlay || guest_reset_n);
    reg  cpu_on /* synthesis maxfan = 16 */;
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n)
            cpu_on <= 1'b0;
        else
            cpu_on <= cpu_run;
    end
    // Local pipeline registers for quasi-static control signals from
    // boot_orchestrator / mem_subsystem to break cross-chip fanout into
    // guest_on / hold_idle / cpu_ce_p / cpu_ce_n / start_confirmed_read.
    reg guest_mode_r;
    reg cpu_quiesce_r;
    reg hold_idle_cond_r;
    wire guest_on = cpu_on && guest_mode_r;
    wire guest_run = guest_reset_n && !boot_overlay;
    reg  [2:0] timing_id;
    reg  [2:0] paging_id_r;
    reg  [3:0] rom_valid_mask_r;
    reg        beta_enable_r;
    reg        divmmc_en_r;
    reg        is_plus3;
    reg        is_tk;
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            guest_mode_r     <= 1'b0;
            cpu_quiesce_r    <= 1'b0;
            hold_idle_cond_r <= 1'b0;
            timing_id        <= OVERLAY_TIMING_ID;
            paging_id_r      <= 3'd0;
            rom_valid_mask_r <= 4'd0;
            beta_enable_r    <= 1'b0;
            divmmc_en_r      <= 1'b0;
            is_plus3         <= 1'b0;
            is_tk            <= (OVERLAY_TIMING_ID == 3'd3 || OVERLAY_TIMING_ID == 3'd4);
        end else begin
            guest_mode_r     <= !boot_overlay && cfg_valid;
            cpu_quiesce_r    <= cpu_quiesce;
            hold_idle_cond_r <= cpu_quiesce || (!boot_overlay && (!cfg_valid || !mem_ready));
            timing_id        <= cfg_valid && !boot_overlay ? cfg_timing_id : OVERLAY_TIMING_ID;
            paging_id_r      <= cfg_paging_id;
            rom_valid_mask_r <= cfg_rom_valid_mask;
            beta_enable_r    <= (cfg_disk_kind == 2'd2 && cfg_paging_id == 3'd4 &&
                                 cfg_rom_valid_mask[2]);
            divmmc_en_r      <= cfg_divmmc_en && cfg_valid && !boot_overlay;
            is_plus3         <= (cfg_paging_id == 3'd3);
            is_tk            <= (timing_id == 3'd3 || timing_id == 3'd4);
        end
    end

    wire [15:0] addr;
    wire [7:0] cpu_DO;
    wire [7:0] cpu_DI;
    wire [1:0] cpu_im_mode;
    wire [2:0] border;
    wire [5:0] dbg_page_7ffd;
    wire [3:0] dbg_page_1ffd;
    wire m1_n, mreq_n, iorq_n, rd_n, wr_n, rfsh_n;
    wire cpu_ce_p, cpu_ce_n, mem_ce_n, ula_int_n;
    wire phase_ready, phase_pending;
    wire early_read;
    wire strobed_memory, strobed_read, mem_write, io_cycle;
    wire unused_raw_strobes = &{mreq_n, rd_n, rfsh_n};
    reg confirmed_read;
    wire guest_read_before_strobes = guest_on && confirmed_read;
    wire memory_cycle = strobed_memory || guest_read_before_strobes;
    wire mem_read = strobed_read || guest_read_before_strobes;
    wire bus_busy = memory_cycle || !iorq_n;
    wire access_cycle = mem_read || mem_write || io_cycle;

    wire ula_bus_valid = guest_on && (memory_cycle || io_cycle);
    wire ula_bus_is_ram;
    wire [2:0] ula_bus_ram_bank;
    reg [2:0] ula_contend_id;
    always @* begin
        case (timing_id)
            3'd1: ula_contend_id = 3'd2;
            3'd2: ula_contend_id = 3'd3;
            3'd3: ula_contend_id = 3'd4;
            3'd4: ula_contend_id = 3'd5;
            3'd5: ula_contend_id = 3'd0;
            default: ula_contend_id = 3'd1;
        endcase
    end

    wire mapped, screen_bank7, paging_locked, beta_active, beta_io_active, divmmc_active;
    wire unused_beta_active = &{1'b0, beta_active, divmmc_active};
    wire decoded_divmmc_ctrl_we, decoded_divmmc_cs_we;
    wire decoded_divmmc_spi_req, decoded_divmmc_spi_we;
    reg  [7:0] divmmc_spi_rdata_r;
    wire [21:0] physical_addr;
    wire io_done;
    reg io_write_done;

    // The clock bridge holds address and data through the next fabric edge.
    // Commit FE and paging writes on that edge, before the next ULA tick.
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n)
            io_write_done <= 1'b0;
        else
            io_write_done <= guest_run && io_done && !wr_n;
    end

    wire start_confirmed_read;
    wire dma_active;
    reg  dma_bus_grant_r;
    wire dma_mem_req, dma_mem_we;
    wire [15:0] dma_mem_addr;
    wire [7:0]  dma_mem_wdata;
    wire dma_io_we, dma_io_re;
    wire [15:0] dma_io_addr;
    wire [7:0]  dma_io_wdata;
    wire [7:0]  dma_port_rdata;
    wire        decoded_dma_port_we, decoded_dma_port_re;
    reg         dma_port_we_r, dma_port_re_r;
    reg  [7:0]  dma_port_wdata_r;
    wire        nextreg_z80n_we;
    wire [7:0]  nextreg_z80n_reg, nextreg_z80n_val;
    wire [2:0]  eff_addr_hi = dma_bus_grant_r ? dma_mem_addr[15:13] : addr[15:13];
    wire [15:0] eff_addr    = dma_bus_grant_r ? dma_mem_addr : addr;

    spectrum_mmu mmu (
        .clk_sys(clk_sys), .rst_n(rst_n), .run(guest_run), .paging_id(paging_id_r),
        .rom_valid_mask(rom_valid_mask_r), .addr({eff_addr_hi, addr[12:0]}),
        .port_write(io_write_done), .port_data(cpu_DO[5:0]),
        .beta_enable(beta_enable_r),
        .divmmc_enable(divmmc_en_r),
        .divmmc_ctrl_we(decoded_divmmc_ctrl_we),
        .divmmc_ctrl_wdata(cpu_DO),
        // Preview the M1 mapping while the address settles. Only a real
        // read consumes the translation or commits an automap transition.
        .opcode_decode(!dma_bus_grant_r && !m1_n && !mem_write),
        .opcode_read(guest_on && !dma_bus_grant_r && (mem_read || start_confirmed_read) && !m1_n),
        .is_ram(ula_bus_is_ram), .ram_bank(ula_bus_ram_bank), .mapped(mapped),
        .physical_addr(physical_addr), .screen_bank7(screen_bank7),
        .paging_locked(paging_locked), .disk_motor(disk_motor),
        .beta_active(beta_active), .beta_io_active(beta_io_active),
        .divmmc_active(divmmc_active),
        .dbg_page_7ffd(dbg_page_7ffd), .dbg_page_1ffd(dbg_page_1ffd)
    );

    // The previous positive phase published the address and the T80pa
    // T1 read decode. Begin the guest read only on acceptance of the
    // negative phase that asserts those strobes. Keep the access live
    // across publication so access_taken covers both views of the read.
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n)
            confirmed_read <= 1'b0;
        else if (!guest_on || strobed_read)
            confirmed_read <= 1'b0;
        else if (mem_ce_n && early_read && !confirmed_read)
            confirmed_read <= 1'b1;
    end

    // Writes and boot accesses continue to use the published bus strobes.
    reg access_taken;
    reg boot_req_r, boot_io_r, boot_we_r;
    reg [15:0] boot_addr_r;
    reg read_pending;
    reg read_done;
    reg [7:0] read_data;
    reg snap_overlay;
    reg turbo_active;
    reg nextreg_turbo_ovr;
    reg nextreg_turbo_val;
    reg nmi_armed;
    reg divmmc_nmi_armed;
    reg nmi_push_seen;
    reg nmi_overlay;
    reg nmi_done_sent;
    // ZX Spectrum Next Layer 2 control state (port 123Bh + NextREGs 0x12..0x17).
    reg        l2_wr_en, l2_visible, l2_rd_en, l2_shadow;
    reg  [1:0] l2_bank_sel;
    reg  [7:0] nextreg_l2_active_bank;
    reg  [7:0] nextreg_l2_shadow_bank;
    reg  [7:0] nextreg_l2_trans_color;
    wire [7:0] sprite_ctrl, sprite_trans, sprite_pixel;
    wire [2:0] nextreg_l2_priority = sprite_ctrl[4:2];
    reg  [7:0] nextreg_l2_scroll_x;
    reg  [7:0] nextreg_l2_scroll_y;
    // Active-line readback (0x1E/0x1F), raster line IRQ (0x22/0x23), fallback (0x4A).
    reg        ula_int_disable;
    reg        line_int_en;
    reg  [8:0] line_int_val;
    reg        line_int_active_r;
    reg  [7:0] nextreg_fallback_color;
    // Clip windows (NextREG 0x18..0x1C): 4 rotating 4-byte windows (0 M4Ks).
    reg  [1:0] clip_l2_idx, clip_spr_idx, clip_ula_idx, clip_tm_idx;
    reg  [7:0] clip_l2_0, clip_l2_1, clip_l2_2, clip_l2_3;
    reg  [7:0] clip_spr_0, clip_spr_1, clip_spr_2, clip_spr_3;
    reg  [7:0] clip_ula_0, clip_ula_1, clip_ula_2, clip_ula_3;
    reg  [7:0] clip_tm_0, clip_tm_1, clip_tm_2, clip_tm_3;
    wire [7:0] l2_active_bank_sub = nextreg_l2_active_bank - 8'd8;
    wire [7:0] l2_shadow_bank_sub = nextreg_l2_shadow_bank - 8'd8;
    wire [2:0] l2_active_bank_idx = l2_active_bank_sub[2:0];
    wire [2:0] l2_shadow_bank_idx = l2_shadow_bank_sub[2:0];
    wire       l2_unused_bank_hi  = &{1'b0, l2_active_bank_sub[7:3], l2_shadow_bank_sub[7:3]};
    wire       l2_in_win = (l2_bank_sel == 2'b11) ? (eff_addr[15:14] != 2'b11) : (eff_addr[15:14] == 2'b00);
    wire       l2_wr_ok  = l2_wr_en && mem_write && l2_in_win;
    wire       l2_rd_ok  = l2_rd_en && mem_read && l2_in_win;
    wire       l2_mem_ok = l2_wr_ok || l2_rd_ok;
    wire       next_l2_rd_ok = l2_rd_en && l2_in_win;
    wire [2:0] l2_page_base = l2_shadow ? l2_shadow_bank_idx : l2_active_bank_idx;
    wire [2:0] l2_page_off  = (l2_bank_sel == 2'b11) ? {1'b0, eff_addr[15:14]} : {1'b0, l2_bank_sel};
    wire [2:0] l2_page_bank = l2_page_base + l2_page_off;
    wire [21:0] l2_phys_addr = {5'b10110, l2_page_bank, eff_addr[13:0]};

    // ZX Spectrum Next 8 KiB MMU (NextREG 0x50..0x57, 128 x 8 KiB = 1 MiB RAM):
    //   pages  0..15  -> SDRAM 0x000000..0x01FFFF (128K classic RAM, 1:1 match)
    //   pages 16..27  -> SDRAM 0x2C0000..0x2D7FFF (96 KiB Layer 2 double buffer)
    //   pages 28..127 -> SDRAM 0x2E0000..0x3A7FFF (800 KiB extended Next RAM)
    // Precompute the 9-bit SDRAM [21:13] base on NextREG write so the address
    // path is a pure 8:1 mux with zero adders or comparators.
    function [8:0] mmu_page_to_base;
        input [6:0] page;
        begin
            if (page < 7'd16)
                mmu_page_to_base = {5'b00000, page[3:0]};
            else if (page < 7'd28)
                mmu_page_to_base = 9'h150 + {2'b00, page};
            else
                mmu_page_to_base = 9'h154 + {2'b00, page};
        end
    endfunction

    reg [7:0] mmu_override;
    reg [6:0] mmu_page0, mmu_page1, mmu_page2, mmu_page3;
    reg [6:0] mmu_page4, mmu_page5, mmu_page6, mmu_page7;
    reg [8:0] mmu_base0, mmu_base1, mmu_base2, mmu_base3;
    reg [8:0] mmu_base4, mmu_base5, mmu_base6, mmu_base7;
    wire [2:0] mmu_slot = eff_addr[15:13];
    wire       mmu_ovr_hit = mmu_override[mmu_slot];
    wire       cpu_mmu_ovr_hit = mmu_override[addr[15:13]];
    reg  [8:0] mmu_cur_base;
    always @* begin
        case (mmu_slot)
            3'd0: mmu_cur_base = mmu_base0;
            3'd1: mmu_cur_base = mmu_base1;
            3'd2: mmu_cur_base = mmu_base2;
            3'd3: mmu_cur_base = mmu_base3;
            3'd4: mmu_cur_base = mmu_base4;
            3'd5: mmu_cur_base = mmu_base5;
            3'd6: mmu_cur_base = mmu_base6;
            default: mmu_cur_base = mmu_base7;
        endcase
    end
    wire [21:0] mmu_phys_addr = {mmu_cur_base, eff_addr[12:0]};
    wire       dma_l2_ok = l2_in_win && (dma_mem_we ? l2_wr_en : l2_rd_en);
    wire [21:0] dma_phys_addr = {dma_l2_ok   ? l2_phys_addr[21:13] :
                                 mmu_ovr_hit ? mmu_cur_base :
                                               physical_addr[21:13],
                                 dma_mem_addr[12:0]};

    assign l2_enable      = l2_visible && guest_run;
    assign l2_active_bank = l2_active_bank_idx;
    assign l2_scroll_x    = nextreg_l2_scroll_x;
    assign l2_scroll_y    = nextreg_l2_scroll_y;

    wire nmi_enter = nmi_armed && nmi_push_seen && guest_on && !m1_n && (addr == 16'h0066);
    wire overlay_page0 = (addr[15:8] == 8'h00);
    wire snap_read_ok = snap_overlay && mem_read && !mem_write && overlay_page0;
    wire nmi_read_ok = nmi_overlay && mem_read && !mem_write && overlay_page0;
    wire nmi_write_ok = nmi_overlay && mem_write && overlay_page0 && (addr[7:6] == 2'b11);
    wire nmi_mem_ok = nmi_read_ok || nmi_write_ok;
    wire mmu_mem_ok = cpu_mmu_ovr_hit && (mem_read || mem_write);
    wire next_snap_read_ok = snap_overlay && overlay_page0;
    wire next_nmi_read_ok  = nmi_overlay && overlay_page0;
    wire guest_mapped = mapped || next_snap_read_ok || next_nmi_read_ok ||
                        next_l2_rd_ok || cpu_mmu_ovr_hit;
    wire guest_access = guest_on && (snap_read_ok || nmi_mem_ok || l2_mem_ok || mmu_mem_ok ||
                        (mapped && (mem_read || (mem_write && ula_bus_is_ram))));
    wire boot_access = cpu_on && boot_overlay && (strobed_read || mem_write || io_cycle);
    reg        cpu_mem_req_r;
    reg [21:0] cpu_mem_addr_r;
    reg        cpu_mem_we_r;
    reg [7:0]  cpu_mem_wdata_r;
    assign cpu_mem_req   = cpu_mem_req_r;
    assign cpu_mem_addr  = cpu_mem_addr_r;
    assign cpu_mem_we    = cpu_mem_we_r;
    assign cpu_mem_wdata = cpu_mem_wdata_r;
    assign boot_bus_req = boot_req_r;
    assign boot_bus_io = boot_io_r;
    assign boot_bus_we = boot_we_r;
    assign boot_bus_addr = boot_addr_r;
    assign boot_bus_wdata = boot_we_r ? cpu_DO : 8'd0;
    wire mem_take = cpu_mem_req && cpu_mem_accept;
    wire boot_take = boot_bus_req && boot_bus_ready;
    wire response_available = access_taken && read_pending && cpu_mem_rvalid;
    wire live_response = guest_on && response_available;

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            snap_overlay     <= 1'b0;
            turbo_active     <= 1'b0;
            nmi_armed        <= 1'b0;
            divmmc_nmi_armed <= 1'b0;
            nmi_push_seen    <= 1'b0;
            nmi_overlay      <= 1'b0;
            nmi_done         <= 1'b0;
            nmi_done_sent    <= 1'b0;
        end else begin
            if (!guest_reset_n || boot_overlay) begin
                snap_overlay     <= cfg_valid && cfg_snap_boot;
                nmi_armed        <= 1'b0;
                divmmc_nmi_armed <= 1'b0;
                nmi_push_seen    <= 1'b0;
                nmi_overlay      <= 1'b0;
                nmi_done         <= 1'b0;
                nmi_done_sent    <= 1'b0;
            end else begin
                if (snap_overlay && live_response && (addr == 16'h00fd))
                    snap_overlay <= 1'b0;

                nmi_done <= 1'b0;
                if (nmi_trigger && guest_on && !snap_overlay && !nmi_overlay && !nmi_armed && !divmmc_nmi_armed) begin
                    nmi_armed     <= 1'b1;
                    nmi_push_seen <= 1'b0;
                end else if (nmi_enter) begin
                    nmi_armed     <= 1'b0;
                    nmi_push_seen <= 1'b0;
                    nmi_overlay   <= 1'b1;
                end else if (nmi_armed && mem_write) begin
                    nmi_push_seen <= 1'b1;
                end

                if (divmmc_nmi_trigger && guest_on && divmmc_en_r && !snap_overlay && !nmi_overlay && !nmi_armed && !divmmc_nmi_armed) begin
                    divmmc_nmi_armed <= 1'b1;
                end else if (divmmc_nmi_armed && guest_on && !m1_n && (addr == 16'h0066)) begin
                    divmmc_nmi_armed <= 1'b0;
                end

                if (nmi_overlay && !nmi_done_sent && live_response && (addr == 16'h00fe)) begin
                    nmi_done      <= 1'b1;
                    nmi_done_sent <= 1'b1;
                end
            end

            turbo_active <= (cpu_on && boot_overlay) ||
                            (guest_on && !snap_overlay && !nmi_overlay &&
                             (nextreg_turbo_ovr ? nextreg_turbo_val : cfg_turbo) && !tap_playing);
        end
    end

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            snap_7ffd   <= 6'd0;
            snap_1ffd   <= 4'd0;
            snap_border <= 3'd0;
            snap_beeper <= 1'b0;
            snap_mic    <= 1'b0;
            snap_im     <= 2'd0;
            snap_ay_sel <= 4'd0;
            snap_psg_en <= 1'b0;
        end else if (nmi_enter) begin
            snap_7ffd   <= dbg_page_7ffd;
            snap_1ffd   <= dbg_page_1ffd;
            snap_border <= border;
            snap_beeper <= beeper_bit;
            snap_mic    <= mic_bit;
            snap_im     <= cpu_im_mode;
            snap_ay_sel <= ay_dbg_sel;
            snap_psg_en <= cfg_psg_enable;
        end
    end

    reg dma_mem_owner;
    reg dma_rd_pending;
    wire dma_mem_accept = dma_mem_owner && mem_take;
    wire dma_mem_rvalid = dma_rd_pending && cpu_mem_rvalid;
    wire read_issue_valid = start_confirmed_read && !access_taken && !read_pending &&
                            guest_mapped;

    // Early reads precede the strobes. Decode them as reads whenever the
    // slot is idle and hold the address until the request retires. This
    // keeps issue qualification off the address register enable.
    wire cpu_l2_select = mem_write ? l2_wr_ok : next_l2_rd_ok;
    wire [21:0] cpu_phys_addr = (!mem_write && next_snap_read_ok) ? {14'h04a0, addr[7:0]} :
                                (mem_write ? nmi_write_ok : next_nmi_read_ok) ? {14'h04a1, addr[7:0]} :
                                cpu_l2_select ? l2_phys_addr :
                                cpu_mmu_ovr_hit ? mmu_phys_addr : physical_addr;

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            cpu_mem_req_r   <= 1'b0;
            cpu_mem_addr_r  <= 22'd0;
            cpu_mem_we_r    <= 1'b0;
            cpu_mem_wdata_r <= 8'd0;
            dma_mem_owner   <= 1'b0;
            dma_rd_pending  <= 1'b0;
        end else begin
            if (!cpu_mem_req_r) begin
                cpu_mem_addr_r  <= dma_bus_grant_r ? dma_phys_addr : cpu_phys_addr;
                cpu_mem_wdata_r <= dma_bus_grant_r ? dma_mem_wdata : cpu_DO;
            end

            if (dma_mem_owner && mem_take && !cpu_mem_we_r)
                dma_rd_pending <= 1'b1;
            else if (cpu_mem_rvalid)
                dma_rd_pending <= 1'b0;

            // Only a DMA grant can own a pending transaction.
            if (!dma_bus_grant_r)
                dma_mem_owner <= 1'b0;

            if (dma_bus_grant_r) begin
                if (!dma_mem_req || (dma_mem_owner && mem_take)) begin
                    cpu_mem_req_r <= 1'b0;
                    cpu_mem_we_r  <= 1'b0;
                    dma_mem_owner <= 1'b0;
                end else if (!cpu_mem_req_r) begin
                    cpu_mem_req_r   <= 1'b1;
                    cpu_mem_we_r    <= dma_mem_we;
                    dma_mem_owner   <= 1'b1;
                end
            end else if (read_issue_valid) begin
                cpu_mem_req_r   <= 1'b1;
                cpu_mem_we_r    <= 1'b0;
            end else if (!guest_access || access_taken || read_pending || mem_take) begin
                cpu_mem_req_r   <= 1'b0;
                cpu_mem_we_r    <= 1'b0;
            end else if (!cpu_mem_req_r) begin
                cpu_mem_req_r   <= 1'b1;
                cpu_mem_we_r    <= mem_write && !snap_read_ok && !nmi_read_ok;
            end
        end
    end

    // Sample the address with the request. The boot decoder sees a stable
    // transaction even when the loader stalls. Keep the T80 bus off the
    // SDRAM request and UART selects without adding a bus phase.
    always @(posedge clk_sys)
        if (!boot_req_r)
            boot_addr_r <= addr;

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            boot_req_r <= 1'b0;
            boot_io_r <= 1'b0;
            boot_we_r <= 1'b0;
        end else if (!boot_access || access_taken || boot_take) begin
            boot_req_r <= 1'b0;
            boot_io_r <= 1'b0;
            boot_we_r <= 1'b0;
        end else begin
            boot_req_r <= 1'b1;
            boot_io_r <= io_cycle;
            boot_we_r <= !wr_n;
        end
    end

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n)
            read_pending <= 1'b0;
        else if (!dma_mem_owner && mem_take && !cpu_mem_we)
            read_pending <= 1'b1;
        else if (cpu_mem_rvalid)
            read_pending <= 1'b0;
    end

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            access_taken <= 1'b0;
            read_done <= 1'b0;
            read_data <= 8'hff;
        end else if (!cpu_on || !access_cycle) begin
            access_taken <= 1'b0;
            read_done <= 1'b0;
        end else begin
            if (mem_take || boot_take)
                access_taken <= 1'b1;
            if (live_response || (boot_take && !boot_bus_we))
                read_done <= 1'b1;
            if (live_response)
                read_data <= cpu_mem_rdata;
            else if (boot_overlay && !read_done)
                read_data <= boot_bus_rdata;
        end
    end

    wire bus_contended;
    reg  bus_contended_r;
    reg  io_ula_mode_r;
    wire [2:0] raster_delay;
    wire [7:0] floating_bus, asic_bus, io_rdata;
    reg  [7:0] io_rdata_r;
    always @(posedge clk_sys) begin
        io_rdata_r      <= io_rdata;
        bus_contended_r <= bus_contended;
        io_ula_mode_r   <= (ula_contend_id == 3'd1 || ula_contend_id == 3'd2 || is_tk);
    end
    reg [2:0] delay_now, delay_prev;
    reg [2:0] mem_wait, io_wait, io_stage;
    reg mem_checked, io_resume, cpu_high;
    reg [1:0] mem_age, io_age;

    // ce_cpu is the positive half of T80pa's bus clock. The interleaved
    // ULA tick provides its negative half. Suppressing a half keeps the
    // phase pending and omits whole T-states from CPU time only.
    wire pos_phase = (turbo_active ? 1'b1 : ce_cpu) && !cpu_high;
    wire neg_phase = (turbo_active ? 1'b1 : (ce_ula && !ce_cpu)) && cpu_high;
    wire hold_idle = !bus_busy && (hold_idle_cond_r || dma_active || dma_bus_grant_r);
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            dma_bus_grant_r  <= 1'b0;
            dma_port_we_r    <= 1'b0;
            dma_port_re_r    <= 1'b0;
            dma_port_wdata_r <= 8'd0;
        end else begin
            dma_bus_grant_r  <= dma_active && guest_on && !bus_busy && !read_pending;
            dma_port_we_r    <= decoded_dma_port_we && !dma_bus_grant_r;
            dma_port_re_r    <= decoded_dma_port_re && !dma_bus_grant_r;
            dma_port_wdata_r <= cpu_DO;
        end
    end
    wire cpu_clock_run = phase_ready && !hold_idle;
    assign cpu_quiesced = cpu_quiesce && cpu_quiesce_r && (!cpu_on || !bus_busy) &&
                          !read_pending && !cpu_mem_req_r && !phase_pending &&
                          !dma_active && !dma_bus_grant_r && !dma_rd_pending;
    // Complete the fabric handshake before releasing the CPU phase.
    wire boot_wait = boot_access && !access_taken;

    // For memory, the address/strobe identify T1 before the next positive
    // edge. For I/O, IORQ starts at T2 and the saved T1 slot is still available.
    wire mem_delay = !turbo_active && memory_cycle && (mem_wait != 3'd0 ||
                     (!mem_checked && bus_contended_r && delay_now != 3'd0));
    wire io_ula_enabled = guest_on && !turbo_active && io_ula_mode_r;
    wire delay_prev_nz = delay_prev != 3'd0;
    wire delay_now_nz = delay_now != 3'd0;
    wire io_early = io_stage == 3'd0 && bus_contended_r && delay_prev_nz;
    wire io_late = io_stage < 3'd4 &&
                   (io_stage < 3'd2 ? (!addr[0] || bus_contended_r) : (addr[0] && bus_contended_r));
    wire io_wait_needed = io_early || (io_late && delay_now_nz);
    wire [2:0] new_io_wait = io_early ? delay_prev : io_late ? delay_now : 3'd0;
    wire io_delay = io_cycle && io_ula_enabled &&
                    (io_wait != 3'd0 || (!io_resume && io_wait_needed));

    // M1 and the final opcode byte of DD/FD CB instructions use the
    // direct data input on this edge. Ordinary operands are latched on
    // the following negative half, so use this earlier deadline for all.
    wire mem_read_due = mem_read && pos_phase && mem_age == 2'd1;
    wire mem_write_due = mem_write && neg_phase && mem_age == 2'd1;
    wire mem_result_ready = read_done || response_available;
    wire late_read = guest_on && guest_mapped && mem_read_due && !mem_result_ready;
    wire late_write = guest_access && mem_write_due && !access_taken && !mem_take;
    // Only the positive phase has a read deadline. While guest I/O is
    // active the bus is busy and the boot bus cannot stall the CPU.
    wire neg_ready = phase_ready && neg_phase && !io_delay && !late_write;
    assign mem_ce_n = phase_ready && neg_phase && !late_write && !hold_idle && !boot_wait;
    // Identical to mem_ce_n when !access_cycle (late_write is 0 when !mem_write,
    // and boot_wait is 0 when guest_on), without a combinational dependency on
    // late_write/guest_access/mapped.
    assign start_confirmed_read = guest_on && early_read && !confirmed_read &&
                                  phase_ready && neg_phase && !hold_idle;
    assign cpu_ce_p = cpu_clock_run && pos_phase && !mem_delay && !boot_wait && !late_read;
    assign cpu_ce_n = neg_ready && !hold_idle && !boot_wait;
    assign io_done = guest_on && io_cycle && neg_ready && io_age == 2'd2;

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            cpu_high <= 1'b0;
            mem_age <= 2'd0;
            io_age <= 2'd0;
            cpu_mem_deadline_miss <= 1'b0;
        end else begin
            if (!cpu_on)
                cpu_high <= 1'b0;
            else if (cpu_ce_p || cpu_ce_n)
                cpu_high <= cpu_ce_p;

            if (!cpu_on || !(mem_read || mem_write))
                mem_age <= 2'd0;
            else if (cpu_ce_p && mem_age != 2'd3)
                mem_age <= mem_age + 2'd1;
            if (!cpu_on || !io_cycle)
                io_age <= 2'd0;
            else if (cpu_ce_n && io_age != 2'd3)
                io_age <= io_age + 2'd1;

            if ((late_read || late_write) && !mem_delay && !turbo_active)
                cpu_mem_deadline_miss <= 1'b1;
        end
    end

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            delay_now <= 3'd0;
            delay_prev <= 3'd0;
            mem_wait <= 3'd0;
            mem_checked <= 1'b0;
            io_wait <= 3'd0;
            io_stage <= 3'd0;
            io_resume <= 1'b0;
        end else begin
            if (ce_cpu) begin
                delay_now <= raster_delay;
                delay_prev <= delay_now;
            end
            if (!guest_on || !memory_cycle) begin
                mem_wait <= 3'd0;
                mem_checked <= 1'b0;
            end else if (pos_phase) begin
                if (mem_wait != 3'd0)
                    mem_wait <= mem_wait - 3'd1;
                else if (!mem_checked && bus_contended_r && delay_now != 3'd0)
                    mem_wait <= delay_now - 3'd1;
                mem_checked <= 1'b1;
            end

            if (!guest_on || !io_cycle) begin
                io_wait <= 3'd0;
                io_stage <= 3'd0;
                io_resume <= 1'b0;
            end else if (neg_phase && io_ula_enabled) begin
                if (io_wait != 3'd0)
                    io_wait <= io_wait - 3'd1;
                else if (io_resume)
                    io_resume <= 1'b0;
                else if (io_stage < 3'd4) begin
                    if (new_io_wait != 3'd0)
                        io_wait <= new_io_wait - 3'd1;
                    io_resume <= !io_early && new_io_wait != 3'd0;
                    io_stage <= io_stage == 3'd0 && !io_early ? 3'd2 : io_stage + 3'd1;
                end
            end
        end
    end

    // cpu_bridge only latches data_in when run (cpu_on) is high, so cpu_DI
    // uses guest_mode_r directly without gating through high-fanout cpu_on.
    wire di_guest_mem_read = guest_mode_r && mem_read;
    wire di_mapped_read = di_guest_mem_read && guest_mapped;
    wire live_data = di_mapped_read && response_available;
    wire saved_data = read_done && (boot_overlay || (di_mapped_read && !response_available));
    wire float_data = di_guest_mem_read && !guest_mapped && !is_plus3;
    wire port_data = guest_mode_r && !mem_read && io_cycle && wr_n;

    // The read sources are mutually exclusive. An idle bus reads as FF.
    assign cpu_DI = ~(({8{live_data}} & ~cpu_mem_rdata) |
                      ({8{saved_data}} & ~read_data) |
                      ({8{float_data}} & ~floating_bus) |
                      ({8{port_data}} & ~io_rdata_r));

    cpu_clock_bridge cpu_bridge (
        .clk_sys(clk_sys), .clk_cpu(clk_cpu), .rst_n(rst_n), .run(cpu_on),
        .advance(cpu_ce_p || cpu_ce_n), .phase_pos(pos_phase),
        .phase_ready(phase_ready), .phase_pending(phase_pending),
        .int_n(boot_overlay || snap_overlay || nmi_overlay ||
               ((ula_int_disable ? 1'b1 : ula_int_n) && !line_int_active_r)),
        .nmi_n(!(nmi_armed || divmmc_nmi_armed)), .im_mode(cpu_im_mode),
        .m1_n(m1_n), .mreq_n(mreq_n),
        .iorq_n(iorq_n), .rd_n(rd_n), .wr_n(wr_n), .rfsh_n(rfsh_n), .addr(addr),
        .data_in(cpu_DI), .data_out(cpu_DO), .early_read(early_read),
        .strobed_memory(strobed_memory), .strobed_read(strobed_read),
        .strobed_write(mem_write), .strobed_io(io_cycle),
        .nextreg_z80n_we(nextreg_z80n_we),
        .nextreg_z80n_reg(nextreg_z80n_reg),
        .nextreg_z80n_val(nextreg_z80n_val)
    );

    z80_dma dma (
        .clk_sys(clk_sys), .rst_n(rst_n), .run(guest_run),
        .port_we(dma_port_we_r), .port_re(dma_port_re_r),
        .port_wdata(dma_port_wdata_r), .port_rdata(dma_port_rdata),
        .dma_active(dma_active), .dma_bus_grant(dma_bus_grant_r),
        .dma_mem_req(dma_mem_req), .dma_mem_addr(dma_mem_addr),
        .dma_mem_we(dma_mem_we), .dma_mem_wdata(dma_mem_wdata),
        .dma_mem_accept(dma_mem_accept), .dma_mem_rvalid(dma_mem_rvalid),
        .dma_mem_rdata(cpu_mem_rdata),
        .dma_io_we(dma_io_we), .dma_io_re(dma_io_re), .dma_io_addr(dma_io_addr),
        .dma_io_wdata(dma_io_wdata), .dma_io_rdata(io_rdata)
    );

    // ULAplus 64x8 palette RAM lives in screen_scanline's upper 256 B (0 extra M4Ks).
    wire        ulaplus_reg_we, ulaplus_data_we;
    wire        nextreg_sel_we, nextreg_data_we, decoded_dac_we, decoded_l2_port_we;
    wire [5:0]  ula_pal_idx;
    reg  [7:0]  ulaplus_reg;
    reg         ulaplus_en;
    reg  [7:0]  nextreg_sel;
    reg         nextreg_turbosound_en;
    reg         nextreg_dac_en;
    reg         nextreg_ay_acb;
    reg  [7:0]  ulaplus_cpu_q;

    wire ulaplus_pal_we = ulaplus_data_we && (ulaplus_reg[7:6] == 2'b00);
    wire [5:0] ulaplus_rd_addr = ula_px_ce ? ula_pal_idx : ulaplus_reg[5:0];
    assign up_wr_en   = ulaplus_pal_we;
    assign up_wr_addr = ulaplus_reg[5:0];
    assign up_wr_data = cpu_DO;
    assign up_rd_req  = ula_px_ce;
    assign up_rd_addr = ulaplus_rd_addr;
    wire ulaplus_active = ulaplus_en && !boot_overlay;
    wire [7:0] ulaplus_rdata = (ulaplus_reg[7:6] == 2'b00) ? ulaplus_cpu_q :
                               (ulaplus_reg[7:6] == 2'b01) ? {7'd0, ulaplus_en} :
                               8'hff;

    // Track current active picture row (0..191) across all timing modes for clip windows.
    // Pre-register the 4 clip-window booleans so 16 comparators never sit on the
    // M4K -> rgb_d1[7:0] compositor critical path at 85.9 MHz.
    reg [7:0] cur_pic_row;
    reg       ula_y_msb_latched;
    reg       line_int_acked;
    reg       l2_in_clip_r, spr_in_clip_r, ula_in_clip_r, tm_in_clip_r;
    wire l2_in_clip_c  = (ula_draw_x >= clip_l2_0)  && (ula_draw_x <= clip_l2_1)  &&
                         (cur_pic_row >= clip_l2_2) && (cur_pic_row <= clip_l2_3);
    wire spr_in_clip_c = (ula_draw_x >= clip_spr_0) && (ula_draw_x <= clip_spr_1) &&
                         (cur_pic_row >= clip_spr_2) && (cur_pic_row <= clip_spr_3);
    wire ula_in_clip_c = (ula_draw_x >= clip_ula_0) && (ula_draw_x <= clip_ula_1) &&
                         (cur_pic_row >= clip_ula_2) && (cur_pic_row <= clip_ula_3);
    wire tm_in_clip_c  = ({1'b0, ula_draw_x} >= {clip_tm_0, 1'b0}) &&
                         ({1'b0, ula_draw_x} <= {clip_tm_1, 1'b1}) &&
                         (cur_pic_row >= clip_tm_2) && (cur_pic_row <= clip_tm_3);

    // Select the RGB332 winner independently of the late classic ULA key.
    // The ULA can only replace that winner with its own colour. Its key
    // therefore drives one enable, never the eight data muxes. Both paths
    // sample the same pixel as ULAplus and reach scanout one clock later.
    wire l2_opaque = l2_active_px && l2_in_clip_r && (l2_pixel != nextreg_l2_trans_color);
    wire sprite_opaque, tile_opaque, tile_over_ula;
    wire spr_vis = sprite_opaque && spr_in_clip_r;
    wire tm_vis  = tile_opaque && tm_in_clip_r;
    wire [7:0] tile_readback;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [7:0] tile_pixel;
    /* verilator lint_on UNUSEDSIGNAL */

    // NR15: SLU, LSU, SUL, LUS, USL, ULS. Modes 6/7 fall back to SLU.
    wire [2:0] order = nextreg_l2_priority;
    wire l2_over_sprite = order == 1 || order == 3 || order == 5;
    wire l2_front = l2_opaque && !(order == 2 || order == 4 || order == 5);
    wire sprite_front = spr_vis && !(order == 3 || order == 4 || order == 5);
    wire sprite_first = spr_vis && !(l2_opaque && l2_over_sprite);
    wire tile_first = tm_vis && !(l2_front || sprite_front);
    wire any_graphics = spr_vis || l2_opaque || tm_vis;
    wire ula_vis = (|ula_color[2:0]) && ula_in_clip_r;
    // Render NextREG 0x4A fallback when all layers are transparent/clipped
    // (only when changed from power-on 0xE3 so classic black paper stays black).
    wire fallback_show = ula_in_picture && !any_graphics && !ula_vis &&
                         (nextreg_fallback_color != 8'he3);
    wire above_ula = sprite_front || l2_front || (tm_vis && tile_over_ula);
    wire graphics_show = above_ula || (any_graphics && !ula_vis) || fallback_show;
    wire [8:0] tile_rgb9;
    wire [7:0] cop_readback;
    wire       cop_we;
    wire [7:0] cop_reg, cop_val;

    // Unified NextREG 0x40-0x44 state for Layer 2 and Sprite 9-bit palettes
    // (Tilemap tracks the same protocol inside next_tilemap.v).
    (* ramstyle = "M4K, no_rw_check" *) reg [8:0] l2_pal  [0:511];
    (* ramstyle = "M4K, no_rw_check" *) reg [8:0] spr_pal [0:511];
    reg [7:0] pal_idx, pal_first;
    reg [7:2] pal_ctrl;
    reg       pal_second;
    reg [8:0] pal_init_addr;
    reg [8:0] l2_pal_q, spr_pal_q, tm_rgb9_d1, fb_rgb9_d1;
    reg       sel_tm_d1, sel_spr_d1, sel_l2_d1;
    reg       graphics_d1;

    reg        nr_write_en_r;
    reg  [7:0] nr_write_reg_r;
    reg  [7:0] nr_write_val_r;
    wire pal_color_we   = nr_write_en_r && (nr_write_reg_r == 8'h41 || (nr_write_reg_r == 8'h44 && pal_second));
    wire [7:0] pal_c8   = (nr_write_reg_r == 8'h41) ? nr_write_val_r : pal_first;
    wire pal_cb0        = (nr_write_reg_r == 8'h41) ? nr_write_val_r[1] : nr_write_val_r[0];
    wire [8:0] pal_c9   = {pal_c8[4:2], pal_c8[7:5], pal_c8[1:0], pal_cb0};
    wire [8:0] pal_init_c9 = {pal_init_addr[4:2], pal_init_addr[7:5], pal_init_addr[1:0], pal_init_addr[1]};
    wire [8:0] pal_waddr   = guest_run ? {pal_ctrl[6], pal_idx} : pal_init_addr;
    wire [8:0] pal_wdata   = guest_run ? pal_c9 : pal_init_c9;
    wire       l2_pal_we   = !guest_run || (pal_color_we && pal_ctrl[5:4] == 2'b01);
    wire       spr_pal_we  = !guest_run || (pal_color_we && pal_ctrl[5:4] == 2'b10);

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) pal_init_addr <= 9'd0;
        else if (!guest_run) pal_init_addr <= pal_init_addr + 9'd1;
    end

    always @(posedge clk_sys) begin
        if (l2_pal_we)  l2_pal[pal_waddr]  <= pal_wdata;
        if (spr_pal_we) spr_pal[pal_waddr] <= pal_wdata;
        l2_pal_q  <= l2_pal[{pal_ctrl[2], l2_pixel}];
        spr_pal_q <= spr_pal[{pal_ctrl[3], sprite_pixel}];
    end

    wire [8:0] gfx_rgb9 = sel_tm_d1  ? tm_rgb9_d1 :
                          sel_spr_d1 ? spr_pal_q  :
                          sel_l2_d1  ? l2_pal_q   :
                                       fb_rgb9_d1;
    wire [8:0] up_rgb9  = {up_rd_data[7:5], up_rd_data[4:2], up_rd_data[1:0], up_rd_data[1]};

    assign ula_pal_en  = graphics_show || ulaplus_active;
    assign ula_pal_rgb = graphics_d1 ? gfx_rgb9 : up_rgb9;
    assign cfg_turbosound_en = nextreg_turbosound_en;
    assign cfg_dac_en        = nextreg_dac_en;
    assign cfg_ay_acb        = nextreg_ay_acb;

    wire eff_turbo_cfg = nextreg_turbo_ovr ? nextreg_turbo_val : cfg_turbo;
    reg [7:0] nextreg_rdata_c;
    reg [7:0] nextreg_rdata;
    always @* begin
        if (addr == 16'h243b) begin
            nextreg_rdata_c = nextreg_sel;
        end else begin
            case (nextreg_sel)
                8'h00:   nextreg_rdata_c = 8'h0a; // Machine ID: ZX Spectrum Next-Lite
                8'h01:   nextreg_rdata_c = 8'h30; // Core Version: 3.0 (Z80N/NextREG/ULAplus)
                8'h03:   nextreg_rdata_c = {5'd0, cfg_timing_id};
                8'h05:   nextreg_rdata_c = {5'd0, (cfg_timing_id == 3'd4), 2'b00};
                8'h06:   nextreg_rdata_c = 8'h81; // F8/hotkey + AY mode
                8'h07:   nextreg_rdata_c = {2'b00, eff_turbo_cfg, 1'b0, 2'b00, eff_turbo_cfg, 1'b0};
                8'h08:   nextreg_rdata_c = {2'b00, nextreg_ay_acb, 1'b0, nextreg_dac_en, 1'b0, nextreg_turbosound_en, 1'b0};
                8'h0a:   nextreg_rdata_c = {3'b000, divmmc_en_r, 4'b0000};
                8'h0e:   nextreg_rdata_c = 8'h11; // Core Sub-version: v0.17.0 (9-bit palettes + Copper)
                8'h12:   nextreg_rdata_c = nextreg_l2_active_bank;
                8'h13:   nextreg_rdata_c = nextreg_l2_shadow_bank;
                8'h14:   nextreg_rdata_c = nextreg_l2_trans_color;
                8'h15:   nextreg_rdata_c = sprite_ctrl;
                8'h4b:   nextreg_rdata_c = sprite_trans;
                8'h16:   nextreg_rdata_c = nextreg_l2_scroll_x;
                8'h17:   nextreg_rdata_c = nextreg_l2_scroll_y;
                8'h18:   nextreg_rdata_c = (clip_l2_idx  == 2'd0) ? clip_l2_0  : (clip_l2_idx  == 2'd1) ? clip_l2_1  : (clip_l2_idx  == 2'd2) ? clip_l2_2  : clip_l2_3;
                8'h19:   nextreg_rdata_c = (clip_spr_idx == 2'd0) ? clip_spr_0 : (clip_spr_idx == 2'd1) ? clip_spr_1 : (clip_spr_idx == 2'd2) ? clip_spr_2 : clip_spr_3;
                8'h1a:   nextreg_rdata_c = (clip_ula_idx == 2'd0) ? clip_ula_0 : (clip_ula_idx == 2'd1) ? clip_ula_1 : (clip_ula_idx == 2'd2) ? clip_ula_2 : clip_ula_3;
                8'h1b:   nextreg_rdata_c = (clip_tm_idx  == 2'd0) ? clip_tm_0  : (clip_tm_idx  == 2'd1) ? clip_tm_1  : (clip_tm_idx  == 2'd2) ? clip_tm_2  : clip_tm_3;
                8'h1c:   nextreg_rdata_c = {clip_tm_idx, clip_ula_idx, clip_spr_idx, clip_l2_idx};
                8'h1e:   nextreg_rdata_c = {7'd0, ula_y_msb_latched};
                8'h1f:   nextreg_rdata_c = ula_y[7:0];
                8'h22:   nextreg_rdata_c = {5'd0, ula_int_disable, line_int_en, line_int_val[8]};
                8'h23:   nextreg_rdata_c = line_int_val[7:0];
                8'h4a:   nextreg_rdata_c = nextreg_fallback_color;
                8'h61, 8'h62:
                    nextreg_rdata_c = cop_readback;
                8'h2f, 8'h30, 8'h31, 8'h40, 8'h4c, 8'h6b, 8'h6c, 8'h6e, 8'h6f:
                    nextreg_rdata_c = tile_readback;
                8'h43:   nextreg_rdata_c = tile_readback;
                8'h50:   nextreg_rdata_c = mmu_override[0] ? {1'b0, mmu_page0} : 8'hff;
                8'h51:   nextreg_rdata_c = mmu_override[1] ? {1'b0, mmu_page1} : 8'hff;
                8'h52:   nextreg_rdata_c = {1'b0, mmu_page2};
                8'h53:   nextreg_rdata_c = {1'b0, mmu_page3};
                8'h54:   nextreg_rdata_c = {1'b0, mmu_page4};
                8'h55:   nextreg_rdata_c = {1'b0, mmu_page5};
                8'h56:   nextreg_rdata_c = {1'b0, mmu_page6};
                8'h57:   nextreg_rdata_c = {1'b0, mmu_page7};
                default: nextreg_rdata_c = 8'h00;
            endcase
        end
    end

    wire       dma_dac_we = dma_io_we && (dma_io_addr[7:0] == 8'hdf || dma_io_addr[7:0] == 8'hfb);
    wire       dma_nr_we  = dma_io_we && (dma_io_addr == 16'h253b);
    wire       io_nr_we   = nextreg_data_we || dma_nr_we;
    wire [7:0] io_nr_val  = dma_nr_we ? dma_io_wdata : cpu_DO;
    wire       nr_write_en  = nextreg_z80n_we || io_nr_we;
    wire [7:0] nr_write_reg = nextreg_z80n_we ? nextreg_z80n_reg : nextreg_sel;
    wire [7:0] nr_write_val = nextreg_z80n_we ? nextreg_z80n_val : io_nr_val;
    // 1-deep skid buffer so concurrent ED 91/92 NEXTREG + 253Bh/DMA write never drops the second.
    reg        nr_skid_en;
    reg  [7:0] nr_skid_reg, nr_skid_val;

    // Sample the next-row metadata together. One fabric tick of latency
    // keeps the profile decode out of the renderer's state and bank enables.
    reg sprite_line_start, sprite_next_picture;
    reg [7:0] sprite_next_row;
    always @(posedge clk_sys) begin
        sprite_line_start <= guest_run && ula_px_ce && ula_x == 0;
        sprite_next_picture <= ula_next_pic_line;
        sprite_next_row <= ula_next_row;
    end

    next_copper copper (
        .clk(clk_sys), .rst_n(rst_n), .run(guest_run),
        .nr_we(nr_write_en_r), .nr_addr(nr_write_reg_r), .nr_data(nr_write_val_r),
        .selected(nextreg_sel), .readback(cop_readback),
        .frame_start(sprite_line_start && ula_y == 9'd0),
        .ula_y(ula_y), .ula_x(ula_x),
        .nr_busy(nr_write_en || nr_skid_en),
        .cop_we(cop_we), .cop_reg(cop_reg), .cop_val(cop_val)
    );

    next_tilemap tiles (
        .clk(clk_sys), .rst_n(rst_n), .run(guest_run), .pause(tile_pause),
        .nr_we(nr_write_en_r), .nr_addr(nr_write_reg_r), .nr_data(nr_write_val_r),
        .selected(nextreg_sel), .readback(tile_readback),
        .line_start(sprite_line_start), .next_picture(sprite_next_picture),
        .next_row(sprite_next_row), .draw_x(ula_draw_x), .in_picture(ula_in_picture),
        .opaque(tile_opaque), .over_ula(tile_over_ula), .rgb(tile_pixel), .rgb9(tile_rgb9),
        .req(tile_req), .addr(tile_addr), .accept(tile_accept),
        .valid(tile_valid), .data(tile_data), .idle(tile_idle)
    );

    next_sprites sprites (
        .clk(clk_sys), .run(rst_n && guest_run),
        .io_we(io_write_done || dma_io_we),
        .port_addr(dma_io_we ? dma_io_addr : addr),
        .data(dma_io_we ? dma_io_wdata : cpu_DO),
        .nr_we(nr_write_en_r), .nr_addr(nr_write_reg_r), .nr_data(nr_write_val_r),
        .line_start(sprite_line_start), .next_picture(sprite_next_picture),
        .next_row(sprite_next_row), .draw_x(ula_draw_x), .in_picture(ula_in_picture),
        .opaque(sprite_opaque), .rgb(sprite_pixel),
        .control(sprite_ctrl), .transparent(sprite_trans)
    );
    always @(posedge clk_sys) begin
        graphics_d1   <= graphics_show;
        l2_in_clip_r  <= l2_in_clip_c;
        spr_in_clip_r <= spr_in_clip_c;
        ula_in_clip_r <= ula_in_clip_c;
        tm_in_clip_r  <= tm_in_clip_c;
        sel_tm_d1     <= tile_first;
        sel_spr_d1    <= sprite_first;
        sel_l2_d1     <= l2_opaque;
        tm_rgb9_d1    <= tile_rgb9;
        fb_rgb9_d1    <= {nextreg_fallback_color[4:2], nextreg_fallback_color[7:5],
                          nextreg_fallback_color[1:0], nextreg_fallback_color[1]};
        nextreg_rdata <= nextreg_rdata_c;
        dac_wdata     <= dma_dac_we ? dma_io_wdata : cpu_DO;
        divmmc_spi_rdata_r <= divmmc_spi_rdata;
        if (nr_write_en) begin
            nr_write_reg_r <= nr_write_reg;
            nr_write_val_r <= nr_write_val;
        end else if (nr_skid_en) begin
            nr_write_reg_r <= nr_skid_reg;
            nr_write_val_r <= nr_skid_val;
        end else if (cop_we) begin
            nr_write_reg_r <= cop_reg;
            nr_write_val_r <= cop_val;
        end
    end

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            ulaplus_reg            <= 8'd0;
            ulaplus_en             <= 1'b0;
            ulaplus_cpu_q          <= 8'd0;
            nextreg_sel            <= 8'd0;
            nextreg_turbo_ovr      <= 1'b0;
            nextreg_turbo_val      <= 1'b0;
            nextreg_turbosound_en  <= 1'b1;
            nextreg_dac_en         <= 1'b1;
            nextreg_ay_acb         <= 1'b0;
            l2_wr_en               <= 1'b0;
            l2_visible             <= 1'b0;
            l2_rd_en               <= 1'b0;
            l2_shadow              <= 1'b0;
            l2_bank_sel            <= 2'd0;
            nextreg_l2_active_bank <= 8'd8;
            nextreg_l2_shadow_bank <= 8'd11;
            nextreg_l2_trans_color <= 8'he3;
            nextreg_l2_scroll_x    <= 8'd0;
            nextreg_l2_scroll_y    <= 8'd0;
            ula_int_disable        <= 1'b0;
            line_int_en            <= 1'b0;
            line_int_val           <= 9'd0;
            line_int_active_r      <= 1'b0;
            line_int_acked         <= 1'b0;
            cur_pic_row            <= 8'd0;
            ula_y_msb_latched      <= 1'b0;
            nextreg_fallback_color <= 8'he3;
            clip_l2_idx <= 2'd0; clip_spr_idx <= 2'd0; clip_ula_idx <= 2'd0; clip_tm_idx <= 2'd0;
            clip_l2_0  <= 8'd0; clip_l2_1  <= 8'd255; clip_l2_2  <= 8'd0; clip_l2_3  <= 8'd191;
            clip_spr_0 <= 8'd0; clip_spr_1 <= 8'd255; clip_spr_2 <= 8'd0; clip_spr_3 <= 8'd191;
            clip_ula_0 <= 8'd0; clip_ula_1 <= 8'd255; clip_ula_2 <= 8'd0; clip_ula_3 <= 8'd191;
            clip_tm_0  <= 8'd0; clip_tm_1  <= 8'd159; clip_tm_2  <= 8'd0; clip_tm_3  <= 8'd255;
            mmu_override           <= 8'h00;
            mmu_page0              <= 7'd0;
            mmu_page1              <= 7'd1;
            mmu_page2              <= 7'd10;
            mmu_page3              <= 7'd11;
            mmu_page4              <= 7'd4;
            mmu_page5              <= 7'd5;
            mmu_page6              <= 7'd0;
            mmu_page7              <= 7'd1;
            mmu_base0              <= 9'd0;
            mmu_base1              <= 9'd1;
            mmu_base2              <= 9'd10;
            mmu_base3              <= 9'd11;
            mmu_base4              <= 9'd4;
            mmu_base5              <= 9'd5;
            mmu_base6              <= 9'd0;
            mmu_base7              <= 9'd1;
            pal_idx                <= 8'd0;
            pal_ctrl               <= 6'd0;
            pal_first              <= 8'd0;
            pal_second             <= 1'b0;
            nr_write_en_r          <= 1'b0;
            nr_skid_en             <= 1'b0;
            nr_skid_reg            <= 8'd0;
            nr_skid_val            <= 8'd0;
            dac_we                 <= 1'b0;
        end else begin
            if (up_rd_cpu_valid)
                ulaplus_cpu_q <= up_rd_data;
            dac_we <= guest_run && (decoded_dac_we || dma_dac_we);
            nr_write_en_r <= guest_run && (nr_write_en || nr_skid_en || cop_we);
            if (!guest_run) begin
                nr_skid_en <= 1'b0;
            end else if (nextreg_z80n_we && io_nr_we) begin
                nr_skid_en  <= 1'b1;
                nr_skid_reg <= nextreg_sel;
                nr_skid_val <= io_nr_val;
            end else if (!nr_write_en && nr_skid_en) begin
                nr_skid_en <= 1'b0;
            end
            if (!guest_run) begin
                ulaplus_reg            <= 8'd0;
                ulaplus_en             <= 1'b0;
                nextreg_sel            <= 8'd0;
                pal_idx                <= 8'd0;
                pal_ctrl               <= 6'd0;
                pal_first              <= 8'd0;
                pal_second             <= 1'b0;
                nextreg_turbo_ovr      <= 1'b0;
                nextreg_turbo_val      <= 1'b0;
                nextreg_turbosound_en  <= 1'b1;
                nextreg_dac_en         <= 1'b1;
                nextreg_ay_acb         <= 1'b0;
                l2_wr_en               <= 1'b0;
                l2_visible             <= 1'b0;
                l2_rd_en               <= 1'b0;
                l2_shadow              <= 1'b0;
                l2_bank_sel            <= 2'd0;
                nextreg_l2_active_bank <= 8'd8;
                nextreg_l2_shadow_bank <= 8'd11;
                nextreg_l2_trans_color <= 8'he3;
                nextreg_l2_scroll_x    <= 8'd0;
                nextreg_l2_scroll_y    <= 8'd0;
                ula_int_disable        <= 1'b0;
                line_int_en            <= 1'b0;
                line_int_val           <= 9'd0;
                line_int_active_r      <= 1'b0;
            line_int_acked         <= 1'b0;
            cur_pic_row            <= 8'd0;
            ula_y_msb_latched      <= 1'b0;
                nextreg_fallback_color <= 8'he3;
                clip_l2_idx <= 2'd0; clip_spr_idx <= 2'd0; clip_ula_idx <= 2'd0; clip_tm_idx <= 2'd0;
                clip_l2_0  <= 8'd0; clip_l2_1  <= 8'd255; clip_l2_2  <= 8'd0; clip_l2_3  <= 8'd191;
                clip_spr_0 <= 8'd0; clip_spr_1 <= 8'd255; clip_spr_2 <= 8'd0; clip_spr_3 <= 8'd191;
                clip_ula_0 <= 8'd0; clip_ula_1 <= 8'd255; clip_ula_2 <= 8'd0; clip_ula_3 <= 8'd191;
                clip_tm_0  <= 8'd0; clip_tm_1  <= 8'd159; clip_tm_2  <= 8'd0; clip_tm_3  <= 8'd255;
                mmu_override           <= 8'h00;
                mmu_page0              <= 7'd0;
                mmu_page1              <= 7'd1;
                mmu_page2              <= 7'd10;
                mmu_page3              <= 7'd11;
                mmu_page4              <= 7'd4;
                mmu_page5              <= 7'd5;
                mmu_page6              <= 7'd0;
                mmu_page7              <= 7'd1;
                mmu_base0              <= 9'd0;
                mmu_base1              <= 9'd1;
                mmu_base2              <= 9'd10;
                mmu_base3              <= 9'd11;
                mmu_base4              <= 9'd4;
                mmu_base5              <= 9'd5;
                mmu_base6              <= 9'd0;
                mmu_base7              <= 9'd1;
            end else begin
                if (ulaplus_reg_we)
                    ulaplus_reg <= cpu_DO;
                if (ulaplus_data_we && (ulaplus_reg[7:6] == 2'b01))
                    ulaplus_en <= cpu_DO[0];
                if (decoded_l2_port_we) begin
                    l2_wr_en    <= cpu_DO[0];
                    l2_visible  <= cpu_DO[1];
                    l2_rd_en    <= cpu_DO[2];
                    l2_shadow   <= cpu_DO[3];
                    l2_bank_sel <= cpu_DO[7:6];
                end
                // Classic 7FFDh paging clears MMU6/MMU7 NextREG override (128K/+2A/Pentagon only)
                if (io_write_done && (paging_id_r == 3'd2 || paging_id_r == 3'd3 || paging_id_r == 3'd4) &&
                    !addr[15] && !addr[1] && (addr[14] || !is_plus3) && !paging_locked) begin
                    mmu_override[7:6] <= 2'b00;
                    mmu_page6         <= {3'd0, cpu_DO[2:0], 1'b0};
                    mmu_page7         <= {3'd0, cpu_DO[2:0], 1'b1};
                    mmu_base6         <= {5'd0, cpu_DO[2:0], 1'b0};
                    mmu_base7         <= {5'd0, cpu_DO[2:0], 1'b1};
                end
                if (nextreg_sel_we)
                    nextreg_sel <= cpu_DO;
                // Latch 0x1E (MSB) when reading 0x1F (LSB) to avoid line-boundary tearing.
                if (io_cycle && !rd_n && addr == 16'h253b && nextreg_sel == 8'h1f)
                    ula_y_msb_latched <= ula_y[8];
                if (guest_run && ula_px_ce && ula_x == 0)
                    cur_pic_row <= ula_next_row;
                // Clear raster line IRQ on M1+IORQ interrupt acknowledge so turbo ISRs never double-fire.
                if (ula_x >= 10'd32 || ula_y != line_int_val) begin
                    line_int_active_r <= 1'b0;
                    line_int_acked    <= 1'b0;
                end else if (line_int_en && !line_int_acked) begin
                    if (!m1_n && !iorq_n) begin
                        line_int_active_r <= 1'b0;
                        line_int_acked    <= 1'b1;
                    end else begin
                        line_int_active_r <= 1'b1;
                    end
                end else begin
                    line_int_active_r <= 1'b0;
                end
                if (nr_write_en_r) begin
                    case (nr_write_reg_r)
                        8'h07: begin
                            nextreg_turbo_ovr <= 1'b1;
                            nextreg_turbo_val <= (nr_write_val_r[1:0] != 2'b00);
                        end
                        8'h08: begin
                            nextreg_turbosound_en <= nr_write_val_r[1];
                            nextreg_dac_en        <= nr_write_val_r[3];
                            nextreg_ay_acb        <= nr_write_val_r[5];
                        end
                        8'h12: nextreg_l2_active_bank <= nr_write_val_r;
                        8'h13: nextreg_l2_shadow_bank <= nr_write_val_r;
                        8'h14: nextreg_l2_trans_color <= nr_write_val_r;
                        8'h16: nextreg_l2_scroll_x    <= nr_write_val_r;
                        8'h17: nextreg_l2_scroll_y    <= nr_write_val_r;
                        8'h18: begin
                            case (clip_l2_idx)
                                2'd0: clip_l2_0 <= nr_write_val_r;
                                2'd1: clip_l2_1 <= nr_write_val_r;
                                2'd2: clip_l2_2 <= nr_write_val_r;
                                2'd3: clip_l2_3 <= nr_write_val_r;
                            endcase
                            clip_l2_idx <= clip_l2_idx + 2'd1;
                        end
                        8'h19: begin
                            case (clip_spr_idx)
                                2'd0: clip_spr_0 <= nr_write_val_r;
                                2'd1: clip_spr_1 <= nr_write_val_r;
                                2'd2: clip_spr_2 <= nr_write_val_r;
                                2'd3: clip_spr_3 <= nr_write_val_r;
                            endcase
                            clip_spr_idx <= clip_spr_idx + 2'd1;
                        end
                        8'h1a: begin
                            case (clip_ula_idx)
                                2'd0: clip_ula_0 <= nr_write_val_r;
                                2'd1: clip_ula_1 <= nr_write_val_r;
                                2'd2: clip_ula_2 <= nr_write_val_r;
                                2'd3: clip_ula_3 <= nr_write_val_r;
                            endcase
                            clip_ula_idx <= clip_ula_idx + 2'd1;
                        end
                        8'h1b: begin
                            case (clip_tm_idx)
                                2'd0: clip_tm_0 <= nr_write_val_r;
                                2'd1: clip_tm_1 <= nr_write_val_r;
                                2'd2: clip_tm_2 <= nr_write_val_r;
                                2'd3: clip_tm_3 <= nr_write_val_r;
                            endcase
                            clip_tm_idx <= clip_tm_idx + 2'd1;
                        end
                        8'h1c: begin
                            if (nr_write_val_r[0]) clip_l2_idx  <= 2'd0;
                            if (nr_write_val_r[1]) clip_spr_idx <= 2'd0;
                            if (nr_write_val_r[2]) clip_ula_idx <= 2'd0;
                            if (nr_write_val_r[3]) clip_tm_idx  <= 2'd0;
                        end
                        8'h22: begin
                            ula_int_disable <= nr_write_val_r[2];
                            line_int_en     <= nr_write_val_r[1];
                            line_int_val[8] <= nr_write_val_r[0];
                        end
                        8'h23: line_int_val[7:0]      <= nr_write_val_r;
                        8'h40: begin
                            pal_idx    <= nr_write_val_r;
                            pal_second <= 1'b0;
                        end
                        8'h41: begin
                            pal_second <= 1'b0;
                            if (!pal_ctrl[7])
                                pal_idx <= pal_idx + 8'd1;
                        end
                        8'h43: begin
                            pal_ctrl   <= nr_write_val_r[7:2];
                            pal_second <= 1'b0;
                            ulaplus_en <= nr_write_val_r[0];
                        end
                        8'h44: begin
                            pal_first  <= nr_write_val_r;
                            pal_second <= !pal_second;
                            if (pal_second && !pal_ctrl[7])
                                pal_idx <= pal_idx + 8'd1;
                        end
                        8'h4a: nextreg_fallback_color <= nr_write_val_r;
                        8'h50: begin
                            mmu_override[0] <= (nr_write_val_r != 8'hff);
                            mmu_page0       <= nr_write_val_r[6:0];
                            mmu_base0       <= mmu_page_to_base(nr_write_val_r[6:0]);
                        end
                        8'h51: begin
                            mmu_override[1] <= (nr_write_val_r != 8'hff);
                            mmu_page1       <= nr_write_val_r[6:0];
                            mmu_base1       <= mmu_page_to_base(nr_write_val_r[6:0]);
                        end
                        8'h52: begin mmu_override[2] <= 1'b1; mmu_page2 <= nr_write_val_r[6:0]; mmu_base2 <= mmu_page_to_base(nr_write_val_r[6:0]); end
                        8'h53: begin mmu_override[3] <= 1'b1; mmu_page3 <= nr_write_val_r[6:0]; mmu_base3 <= mmu_page_to_base(nr_write_val_r[6:0]); end
                        8'h54: begin mmu_override[4] <= 1'b1; mmu_page4 <= nr_write_val_r[6:0]; mmu_base4 <= mmu_page_to_base(nr_write_val_r[6:0]); end
                        8'h55: begin mmu_override[5] <= 1'b1; mmu_page5 <= nr_write_val_r[6:0]; mmu_base5 <= mmu_page_to_base(nr_write_val_r[6:0]); end
                        8'h56: begin mmu_override[6] <= 1'b1; mmu_page6 <= nr_write_val_r[6:0]; mmu_base6 <= mmu_page_to_base(nr_write_val_r[6:0]); end
                        8'h57: begin mmu_override[7] <= 1'b1; mmu_page7 <= nr_write_val_r[6:0]; mmu_base7 <= mmu_page_to_base(nr_write_val_r[6:0]); end
                        default: ;
                    endcase
                end
            end
        end
    end

    spectrum_ula ula (
        .clk_sys(clk_sys), .rst_n(rst_n), .run(boot_overlay || guest_reset_n),
        .ce_cpu(ce_cpu), .ce_ula(ce_ula), .timing_id(timing_id),
        .border(boot_overlay ? 3'd0 : border), .screen_bank7(!boot_overlay && screen_bank7),
        .ulaplus_en(ulaplus_active),
        .screen_rd_req(screen_rd_req), .screen_rd_bank7(screen_rd_bank7),
        .screen_rd_offset(screen_rd_offset), .screen_rd_valid(screen_rd_valid),
        .screen_rd_data(screen_rd_data), .ula_px_ce(ula_px_ce), .ula_color(ula_color),
        .ula_pal_idx(ula_pal_idx),
        .ula_in_picture(ula_in_picture), .ula_draw_x(ula_draw_x),
        .ula_next_pic_line(ula_next_pic_line), .ula_next_row(ula_next_row),
        .ula_x(ula_x), .ula_y(ula_y), .ula_hs_n(ula_hs_n), .ula_vs_n(ula_vs_n),
        .ula_blank(ula_blank), .int_n(ula_int_n), .ula_bus_valid(ula_bus_valid),
        .ula_bus_is_ram(ula_bus_is_ram), .ula_bus_ram_bank(ula_bus_ram_bank),
        .ula_contend_id(ula_contend_id), .bus_contended(bus_contended), .raster_delay(raster_delay),
        .contended_transfer(is_plus3 && bus_contended_r &&
                            ((mem_read_due && cpu_ce_p) || (mem_write_due && mem_ce_n))),
        .transfer_data(mem_write ? cpu_DO : (response_available ? cpu_mem_rdata : read_data)),
        .floating_bus(floating_bus),
        .asic_bus(asic_bus)
    );

    assign psg_ce = ce_psg && rst_n && guest_run && cfg_valid && cfg_psg_enable;
    assign disk_wdata = cpu_DO;
    assign uart_wdata = cpu_DO;
    wire decoded_ay_req;
    wire [1:0] decoded_ay_op;
    reg ay_pending;
    wire decoded_uart_req, decoded_uart_we;
    reg uart_req_r, uart_we_r;

    // Isolate CPU port decode from the AY register and envelope enables.
    // I/O completes on a negative phase, leaving a fabric cycle to deliver
    // the command before the next possible PSG tick. Readback stays live.
    wire [15:0] eff_io_addr  = dma_bus_grant_r ? dma_io_addr : addr;
    wire [7:0]  eff_io_wdata = dma_bus_grant_r ? dma_io_wdata : cpu_DO;

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            ay_pending          <= 1'b0;
            uart_req_r          <= 1'b0;
            uart_we_r           <= 1'b0;
            divmmc_spi_cs_we    <= 1'b0;
            divmmc_spi_cs_n     <= 1'b1;
            divmmc_spi_tx_start <= 1'b0;
            divmmc_spi_tx_data  <= 8'hff;
        end else begin
            ay_pending          <= guest_run && decoded_ay_req;
            uart_req_r          <= guest_run && decoded_uart_req;
            uart_we_r           <= decoded_uart_we;
            divmmc_spi_cs_we    <= guest_run && decoded_divmmc_cs_we;
            divmmc_spi_cs_n     <= eff_io_wdata[0];
            divmmc_spi_tx_start <= guest_run && decoded_divmmc_spi_req;
            divmmc_spi_tx_data  <= decoded_divmmc_spi_we ? eff_io_wdata : 8'hff;
        end
    end
    always @(posedge clk_sys) begin
        ay_op <= decoded_ay_op;
        ay_wdata <= eff_io_wdata;
    end
    assign ay_req = ay_pending && guest_run;
    assign uart_req = uart_req_r && guest_run;
    assign uart_we  = uart_we_r;

    spectrum_io io (
        .clk_sys(clk_sys), .rst_n(rst_n), .run(guest_run), .addr(eff_io_addr), .wdata(eff_io_wdata[4:0]),
        .cycle_done(io_done || dma_io_re || dma_io_we), .write_cycle(dma_io_we ? 1'b1 : !wr_n),
        .write_done(io_write_done || dma_io_we),
        .is_tk(is_tk), .is_plus3(is_plus3),
        .paging_locked(paging_locked), .floating_bus(floating_bus), .asic_bus(asic_bus),
        .key_matrix_n(key_matrix_n), .joy1(joy1), .joy2(joy2), .cfg_input_map_id(cfg_input_map_id),
        .cfg_joy1_b_map(cfg_joy1_b_map), .cfg_joy2_b_map(cfg_joy2_b_map),
        .cfg_joy1_custom(cfg_joy1_custom), .ear_bit(ear_bit),
        .border(border), .mic_bit(mic_bit), .beeper_bit(beeper_bit), .cfg_psg_enable(cfg_psg_enable),
        .ay_req(decoded_ay_req), .ay_op(decoded_ay_op), .ay_rdata(ay_rdata),
        .plus3_disk(is_plus3 && cfg_disk_kind == 2'd1),
        .beta_active(beta_io_active), .disk_req(disk_req), .disk_we(disk_we), .disk_reg(disk_reg),
        .disk_rdata(disk_rdata),
        .uart_req(decoded_uart_req), .uart_we(decoded_uart_we), .uart_reg(uart_reg), .uart_rdata(uart_rdata),
        .ulaplus_reg_we(ulaplus_reg_we), .ulaplus_data_we(ulaplus_data_we),
        .ulaplus_rdata(ulaplus_rdata),
        .nextreg_sel_we(nextreg_sel_we), .nextreg_data_we(nextreg_data_we),
        .nextreg_rdata(nextreg_rdata),
        .dac_we(decoded_dac_we),
        .divmmc_enable(divmmc_en_r),
        .divmmc_ctrl_we(decoded_divmmc_ctrl_we),
        .divmmc_cs_we(decoded_divmmc_cs_we),
        .divmmc_spi_req(decoded_divmmc_spi_req),
        .divmmc_spi_we(decoded_divmmc_spi_we),
        .divmmc_spi_rdata(divmmc_spi_rdata_r),
        .l2_port_we(decoded_l2_port_we),
        .dma_port_we(decoded_dma_port_we),
        .dma_port_re(decoded_dma_port_re),
        .dma_port_rdata(dma_port_rdata),
        .rdata(io_rdata)
    );
endmodule
