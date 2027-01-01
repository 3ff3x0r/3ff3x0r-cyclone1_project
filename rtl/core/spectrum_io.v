module spectrum_io (
    input  wire        clk_sys,
    input  wire        rst_n,
    input  wire        run,
    input  wire [15:0] addr,
    input  wire [4:0]  wdata,
    input  wire        cycle_done,
    input  wire        write_cycle,
    input  wire        write_done,
    input  wire        is_tk,
    input  wire        is_plus3,
    input  wire        paging_locked,
    input  wire [7:0]  floating_bus,
    input  wire [7:0]  asic_bus,
    input  wire [39:0] key_matrix_n,
    input  wire [5:0]  joy1,
    input  wire [5:0]  joy2,
    input  wire [1:0]  cfg_input_map_id,
    input  wire [1:0]  cfg_joy1_b_map,
    input  wire [1:0]  cfg_joy2_b_map,
    input  wire [35:0] cfg_joy1_custom,
    input  wire        ear_bit,
    output reg  [2:0]  border,
    output reg         mic_bit,
    output reg         beeper_bit,
    input  wire        cfg_psg_enable,
    output wire        ay_req,
    output wire [1:0]  ay_op,
    input  wire [7:0]  ay_rdata,
    input  wire        plus3_disk,
    input  wire        beta_active,
    output wire        disk_req,
    output wire        disk_we,
    output reg  [2:0]  disk_reg,
    input  wire [7:0]  disk_rdata,
    output wire        uart_req,
    output wire        uart_we,
    output wire [1:0]  uart_reg,
    input  wire [7:0]  uart_rdata,
    output wire        ulaplus_reg_we,
    output wire        ulaplus_data_we,
    input  wire [7:0]  ulaplus_rdata,
    output wire        nextreg_sel_we,
    output wire        nextreg_data_we,
    input  wire [7:0]  nextreg_rdata,
    output wire        dac_we,
    input  wire        divmmc_enable,
    output wire        divmmc_ctrl_we,
    output wire        divmmc_cs_we,
    output wire        divmmc_spi_req,
    output wire        divmmc_spi_we,
    input  wire [7:0]  divmmc_spi_rdata,
    output wire        l2_port_we,
    output wire        dma_port_we,
    output wire        dma_port_re,
    input  wire [7:0]  dma_port_rdata,
    output reg  [7:0]  rdata
);
    wire fe_select = !addr[0];
    wire ay_port = cfg_psg_enable && addr[15] && !addr[1];
    wire ay_read = ay_port && (addr[14] || is_plus3);
    assign ay_req = cycle_done && (write_cycle ? ay_port : ay_read);
    assign ay_op = !write_cycle ? 2'd2 : {1'b0, !addr[14]};

    wire both_sinclair = cfg_input_map_id == 2'd0;
    wire kempston = cfg_input_map_id == 2'd1;
    wire custom_joy1 = cfg_input_map_id == 2'd3;
    wire use_joysticks = both_sinclair || kempston || custom_joy1;
    wire [5:0] kempston_data = {joy1[5] && cfg_joy1_b_map == 2'd3,
                               joy1[4], joy1[0], joy1[1], joy1[2], joy1[3]};
    reg [39:0] keys_n;
    reg [4:0] selected_keys;
    integer row;
    integer j;
    reg [2:0] j_row, j_col;
    always @* begin
        j_row = 3'd0;
        j_col = 3'd7;
        keys_n = key_matrix_n;
        if (both_sinclair)
            keys_n[24:20] = keys_n[24:20] & ~{joy1[2], joy1[3], joy1[1], joy1[0], joy1[4]};
        if (use_joysticks) begin
            keys_n[19:15] = keys_n[19:15] & ~{joy2[4], joy2[0], joy2[1], joy2[3], joy2[2]};
            keys_n[35] = keys_n[35] && !((!custom_joy1 && joy1[5] && cfg_joy1_b_map == 2'd1) ||
                                         (joy2[5] && cfg_joy2_b_map == 2'd1));
            keys_n[36] = keys_n[36] && !((!custom_joy1 && joy1[5] && cfg_joy1_b_map == 2'd2) ||
                                         (joy2[5] && cfg_joy2_b_map == 2'd2));
        end
        selected_keys = 5'h1f;
        for (row = 0; row < 8; row = row + 1)
            if (!addr[8 + row])
                selected_keys = selected_keys & keys_n[5 * row +: 5];

        // Compact 6-input custom Joy 1 remapper: each entry is {row[2:0], col[2:0]},
        // with col >= 5 (e.g. 6'h3f) meaning unmapped.
        if (custom_joy1) begin
            for (j = 0; j < 6; j = j + 1) begin
                j_row = cfg_joy1_custom[6 * j + 3 +: 3];
                j_col = cfg_joy1_custom[6 * j     +: 3];
                if (joy1[j] && !addr[8 + j_row] && (j_col < 3'd5))
                    selected_keys[j_col] = 1'b0;
            end
        end
    end

    reg disk_selected;
    always @* begin
        disk_selected = 1'b0;
        disk_reg = 3'd0;
        if (plus3_disk) begin
            case (addr & 16'hf002)
                16'h2000: disk_selected = !write_cycle;
                16'h3000: begin
                    disk_selected = 1'b1;
                    disk_reg = 3'd1;
                end
                default: begin end
            endcase
        end else if (beta_active) begin
            disk_selected = addr[4:0] == 5'h1f;
            disk_reg = (&addr[7:5]) ? 3'd4 : {1'b0, addr[6:5]};
            disk_selected = disk_selected && (!addr[7] || (&addr[7:5]));
        end
    end

    assign disk_req = cycle_done && disk_selected;
    assign disk_we = write_cycle;

    // ZX Spectrum Next UART ports: 133Bh (TX/status), 143Bh (RX/prescaler), 153Bh (select)
    wire uart_selected = (addr[7:0] == 8'h3b) &&
                         (addr[15:8] == 8'h13 || addr[15:8] == 8'h14 || addr[15:8] == 8'h15);
    assign uart_req = cycle_done && uart_selected;
    assign uart_we  = write_cycle;
    assign uart_reg = addr[10] ? {addr[8], !addr[8]} : 2'd0;

    // ULAplus ports: BF3Bh (register select, write-only), FF3Bh (data read/write)
    wire ulaplus_reg_sel  = (addr == 16'hbf3b);
    wire ulaplus_data_sel = (addr == 16'hff3b);
    assign ulaplus_reg_we  = write_done && ulaplus_reg_sel;
    assign ulaplus_data_we = write_done && ulaplus_data_sel;

    // ZX Spectrum NextREG ports: 243Bh (select R/W), 253Bh (data R/W)
    wire nextreg_sel_hit  = (addr == 16'h243b);
    wire nextreg_data_hit = (addr == 16'h253b);
    assign nextreg_sel_we  = write_done && nextreg_sel_hit;
    assign nextreg_data_we = write_done && nextreg_data_hit;

    // SpecDrum (DFh) / Covox (FBh) 8-bit DAC write strobe
    assign dac_we = write_done && (addr[7:0] == 8'hdf || addr[7:0] == 8'hfb);

    // DivMMC ports: E3h (control write), E7h (SD CS write), EBh (SPI data R/W)
    wire divmmc_spi_sel = divmmc_enable && (addr[7:0] == 8'heb);
    assign divmmc_ctrl_we = write_done && divmmc_enable && (addr[7:0] == 8'he3);
    assign divmmc_cs_we   = write_done && divmmc_enable && (addr[7:0] == 8'he7);
    assign divmmc_spi_req = cycle_done && divmmc_spi_sel;
    assign divmmc_spi_we  = write_cycle;

    // ZX Spectrum Next Layer 2 Access Port: 123Bh (write)
    assign l2_port_we = write_done && (addr == 16'h123b);

    // ZX Spectrum Next Z80-DMA (zxnDMA): ports 6Bh and 0Bh (R/W)
    wire dma_port_sel = (addr[7:0] == 8'h6b) || (addr[7:0] == 8'h0b);
    assign dma_port_we = write_done && dma_port_sel;
    assign dma_port_re = cycle_done && !write_cycle && dma_port_sel;

    // Extended ports have distinct addresses, all ending in 11 and none
    // aliasing Kempston/Beta. Predecode the group once so the registered
    // read path does not traverse a chain of eight priority muxes.
    wire extended = uart_selected || ulaplus_data_sel || nextreg_sel_hit ||
                    nextreg_data_hit || divmmc_spi_sel || dma_port_sel;
    reg sel_extended_r;
    reg [4:0] selected_keys_r;
    reg sel_asic_r, sel_fe_r, sel_kempston_r, sel_ay_read_r;
    reg sel_disk_r, sel_uart_r, sel_ulaplus_r, sel_nextreg_r, sel_divmmc_r, sel_dma_r;
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            sel_extended_r  <= 1'b0;
            selected_keys_r <= 5'h1f;
            sel_asic_r      <= 1'b0;
            sel_fe_r        <= 1'b0;
            sel_kempston_r  <= 1'b0;
            sel_ay_read_r   <= 1'b0;
            sel_disk_r      <= 1'b0;
            sel_uart_r      <= 1'b0;
            sel_ulaplus_r   <= 1'b0;
            sel_nextreg_r   <= 1'b0;
            sel_divmmc_r    <= 1'b0;
            sel_dma_r       <= 1'b0;
        end else begin
            sel_extended_r  <= extended;
            selected_keys_r <= selected_keys;
            sel_asic_r      <= is_plus3 && !paging_locked && (addr & 16'hf003) == 16'h0001;
            sel_fe_r        <= fe_select;
            sel_kempston_r  <= kempston && (addr[7:0] == 8'h1f);
            sel_ay_read_r   <= ay_read;
            sel_disk_r      <= disk_selected;
            sel_uart_r      <= uart_selected;
            sel_ulaplus_r   <= ulaplus_data_sel;
            sel_nextreg_r   <= nextreg_sel_hit || nextreg_data_hit;
            sel_divmmc_r    <= divmmc_spi_sel;
            sel_dma_r       <= dma_port_sel;
        end
    end

    always @* begin
        if (is_plus3)
            rdata = sel_asic_r ? (asic_bus | 8'h01) : 8'hff;
        else
            rdata = floating_bus;

        if (sel_fe_r)
            rdata = {!is_tk, ear_bit, !is_tk || floating_bus[5], selected_keys_r};
        else if (sel_kempston_r)
            rdata = {2'b00, kempston_data};
        if (sel_ay_read_r)
            rdata = ay_rdata;
        if (sel_disk_r)
            rdata = disk_rdata;
        if (sel_extended_r)
            rdata = ({8{sel_uart_r}}    & uart_rdata) |
                    ({8{sel_ulaplus_r}} & ulaplus_rdata) |
                    ({8{sel_nextreg_r}} & nextreg_rdata) |
                    ({8{sel_divmmc_r}}  & divmmc_spi_rdata) |
                    ({8{sel_dma_r}}     & dma_port_rdata);
    end

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            border <= 3'd0;
            mic_bit <= 1'b0;
            beeper_bit <= 1'b0;
        end else if (!run) begin
            border <= 3'd0;
            mic_bit <= 1'b0;
            beeper_bit <= 1'b0;
        end else if (write_done && fe_select) begin
            border <= wdata[2:0];
            mic_bit <= wdata[3];
            beeper_bit <= wdata[4];
        end
    end
endmodule
