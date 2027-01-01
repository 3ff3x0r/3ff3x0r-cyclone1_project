module spectrum_mmu (
    input  wire        clk_sys,
    input  wire        rst_n,
    input  wire        run,
    input  wire [2:0]  paging_id,
    input  wire [3:0]  rom_valid_mask,
    input  wire [15:0] addr,
    input  wire        port_write,
    input  wire [5:0]  port_data,
    input  wire        beta_enable,
    input  wire        divmmc_enable,
    input  wire        divmmc_ctrl_we,
    input  wire [7:0]  divmmc_ctrl_wdata,
    input  wire        opcode_decode,
    input  wire        opcode_read,
    output reg         is_ram,
    output reg  [2:0]  ram_bank,
    output wire        mapped,
    output wire [21:0] physical_addr,
    output wire        screen_bank7,
    output wire        paging_locked,
    output wire        disk_motor,
    output wire        beta_active,
    output wire        beta_io_active,
    output wire        divmmc_active,
    output wire [5:0]  dbg_page_7ffd,
    output wire [3:0]  dbg_page_1ffd
);
    reg [5:0] page_7ffd;
    reg [3:0] page_1ffd;
    reg beta_rom;
    reg opcode_seen;

    // DivMMC control (port E3h) & M1 auto-paging state
    wire unused_divmmc_bits = &{1'b0, divmmc_ctrl_wdata[5:4]};
    reg       divmmc_conmem;
    reg       divmmc_mapram;
    reg [3:0] divmmc_bank;
    reg       divmmc_automap;
    reg       divmmc_automap_next;

    wire plus3 = paging_id == 3'd3;
    wire pentagon = paging_id == 3'd4;
    wire paged = paging_id == 3'd2 || plus3 || pentagon;
    wire all_ram = plus3 && page_1ffd[0];
    wire select_7ffd = plus3 ? ((addr & 16'hc002) == 16'h4000) :
                               ((addr & 16'h8002) == 16'h0000);
    wire select_1ffd = (addr & 16'hf002) == 16'h1000;
    wire beta_entry = beta_enable && page_7ffd[4] && addr[15:8] == 8'h3d;
    wire beta_exit = addr[15:14] != 2'b00;
    wire [1:0] normal_rom_slot = {plus3 && page_1ffd[2], paged && page_7ffd[4]};
    wire [1:0] rom_slot = beta_active ? 2'd2 : normal_rom_slot;
    wire rom_mapped = beta_active ? rom_valid_mask[2] : rom_valid_mask[normal_rom_slot];

    // DivMMC M1 trap addresses (standard esxDOS specification):
    //   Instant entry: 0x3D00..0x3DFF (maps immediately on this M1 fetch)
    //   Delayed entry: 0x0000, 0x0008, 0x0038, 0x0066, 0x04C6, 0x0562 (maps after M1 fetch)
    //   Delayed exit:  0x1FF8..0x1FFF (unmaps after M1 fetch)
    wire divmmc_instant_on = divmmc_enable && !all_ram && (addr[15:8] == 8'h3d);
    wire divmmc_delayed_on = divmmc_enable && !all_ram &&
                             (addr == 16'h0000 || addr == 16'h0008 ||
                              addr == 16'h0038 || addr == 16'h0066 ||
                              addr == 16'h04c6 || addr == 16'h0562);
    wire divmmc_delayed_off = divmmc_enable && (addr[15:3] == 13'h03ff);
    wire divmmc_automap_now = divmmc_automap || (opcode_decode && divmmc_instant_on);
    wire divmmc_paged_reg = divmmc_enable && !all_ram && (divmmc_conmem || divmmc_automap);
    wire divmmc_paged = divmmc_enable && !all_ram && (divmmc_conmem || divmmc_automap_now);
    wire divmmc_low_win = divmmc_paged && (addr[15:14] == 2'b00);
    wire divmmc_ram_wp  = !divmmc_conmem && divmmc_mapram && (divmmc_bank == 4'd3);

    // SDRAM physical addresses for DivMMC (0 extra M4Ks):
    //   0x280000..0x281FFF: 8 KiB DivMMC EEPROM (ESXMMC.ROM)
    //   0x2A0000..0x2BFFFF: 128 KiB DivMMC RAM (16 x 8 KiB banks, bank 3 = 0x2A6000)
    wire [21:0] divmmc_phys_addr = !addr[13] ?
                                   ((divmmc_conmem || !divmmc_mapram) ?
                                        {9'h140, addr[12:0]} :
                                        {9'h153, addr[12:0]}) :
                                   {5'b10101, divmmc_bank, addr[12:0]};

    assign beta_active = beta_enable && !divmmc_enable &&
                         (opcode_decode ? (!beta_exit && (beta_rom || beta_entry)) : beta_rom);
    assign beta_io_active = beta_enable && !divmmc_enable && beta_rom;
    assign divmmc_active = divmmc_paged;
    assign screen_bank7 = paged && page_7ffd[3];
    assign paging_locked = page_7ffd[5];
    assign disk_motor = plus3 && page_1ffd[3];
    assign mapped = is_ram || ((addr[15:14] == 2'b00) && (divmmc_paged || rom_mapped));
    assign physical_addr = divmmc_low_win ? divmmc_phys_addr :
                           is_ram         ? {5'd0, ram_bank, addr[13:0]} :
                                            {6'd2, rom_slot, addr[13:0]};
    assign dbg_page_7ffd = page_7ffd;
    assign dbg_page_1ffd = page_1ffd;

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            page_7ffd <= 6'd0;
            page_1ffd <= 4'd0;
            beta_rom <= 1'b0;
            opcode_seen <= 1'b0;
            divmmc_conmem <= 1'b0;
            divmmc_mapram <= 1'b0;
            divmmc_bank <= 4'd0;
            divmmc_automap <= 1'b0;
            divmmc_automap_next <= 1'b0;
        end else if (!run) begin
            page_7ffd <= 6'd0;
            page_1ffd <= 4'd0;
            beta_rom <= 1'b0;
            opcode_seen <= 1'b0;
            divmmc_conmem <= 1'b0;
            divmmc_mapram <= 1'b0;
            divmmc_bank <= 4'd0;
            divmmc_automap <= 1'b0;
            divmmc_automap_next <= 1'b0;
        end else begin
            if (port_write && plus3 && select_1ffd && !paging_locked)
                page_1ffd <= port_data[3:0];
            if (port_write && paged && select_7ffd && !paging_locked)
                page_7ffd <= port_data;
            if (divmmc_enable && divmmc_ctrl_we) begin
                divmmc_conmem <= divmmc_ctrl_wdata[7];
                if (divmmc_ctrl_wdata[6])
                    divmmc_mapram <= 1'b1; // MAPRAM is sticky until reset
                divmmc_bank   <= divmmc_ctrl_wdata[3:0];
            end

            opcode_seen <= opcode_read;
            if (opcode_read && !opcode_seen) begin
                beta_rom <= beta_active;
                if (divmmc_instant_on) begin
                    divmmc_automap      <= 1'b1;
                    divmmc_automap_next <= 1'b1;
                end else if (divmmc_delayed_on) begin
                    divmmc_automap_next <= 1'b1;
                end else if (divmmc_delayed_off) begin
                    divmmc_automap_next <= 1'b0;
                end else begin
                    divmmc_automap_next <= divmmc_automap;
                end
            end else if (!opcode_read && opcode_seen) begin
                // Apply delayed entry/exit once the M1 fetch completes.
                divmmc_automap <= divmmc_automap_next;
            end
        end
    end

    always @* begin
        is_ram = 1'b1;
        ram_bank = 3'd0;
        if (all_ram) begin
            case (addr[15:14])
                2'd0: ram_bank = (page_1ffd[2:1] == 2'd0) ? 3'd0 : 3'd4;
                2'd1: begin
                    case (page_1ffd[2:1])
                        2'd0: ram_bank = 3'd1;
                        2'd3: ram_bank = 3'd7;
                        default: ram_bank = 3'd5;
                    endcase
                end
                2'd2: ram_bank = (page_1ffd[2:1] == 2'd0) ? 3'd2 : 3'd6;
                2'd3: ram_bank = (page_1ffd[2:1] == 2'd1) ? 3'd7 : 3'd3;
            endcase
        end else begin
            case (addr[15:14])
                2'd0: is_ram = divmmc_paged_reg && addr[13] && !divmmc_ram_wp;
                2'd1: ram_bank = 3'd5;
                2'd2: begin
                    is_ram = paging_id != 3'd0;
                    ram_bank = 3'd2;
                end
                2'd3: begin
                    is_ram = paging_id != 3'd0;
                    ram_bank = paged ? page_7ffd[2:0] : 3'd0;
                end
            endcase
        end
    end
endmodule
