// Read-only Beta Disk for one complete 80 x 2 x 16 x 256 TRD in SDRAM.
// CPU register indices are supplied by spectrum_io only in the TR-DOS ROM.
module beta_disk (
    input wire clk_sys, rst_n, ce_cpu,
    input wire enabled, media_quiesce,
    input wire disk_req, disk_we,
    input wire [2:0] disk_reg,
    input wire [7:0] disk_wdata,
    output reg [7:0] disk_rdata,

    output wire rd_req,
    output wire [21:0] rd_addr,
    input wire rd_accept, rd_valid,
    input wire [7:0] rd_data,
    output wire idle
);
    localparam [2:0] COMMAND = 3'd0, TRACK = 3'd1, SECTOR = 3'd2,
                     DATA = 3'd3, SYSTEM = 3'd4;
    localparam [2:0] WAIT_CMD = 3'd0, SETTLE = 3'd1, FETCH = 3'd2,
                     RESPONSE = 3'd3, PACE = 3'd4, DRQ = 3'd5,
                     ADDRESS = 3'd6;
    reg [2:0] state;
    reg [7:0] track, sector, data_byte, head;
    reg drive_a, side, released, step_out, head_loaded;
    reg intrq, type_one, record_error, write_protect;
    reg multi, read_address;
    reg [7:0] position;
    reg [11:0] sector_page;
    reg [6:0] delay_ticks;
    reg [19:0] rotation;
    reg [4:0] id_sector;
    reg [15:0] id_crc;
    reg [3:0] crc_bits;
    reg [7:0] crc_shift;
    reg pending;

    // Register the late CPU strobe before decoding commands. Readback is
    // combinational throughout the access, before any read side effects.
    reg access, writing;
    reg [2:0] selected;
    reg [7:0] value;
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            access <= 1'b0;
            writing <= 1'b0;
            selected <= 3'd0;
            value <= 8'd0;
        end else begin
            access <= disk_req && enabled && !media_quiesce;
            writing <= disk_we;
            selected <= disk_reg;
            value <= disk_wdata;
        end
    end

    wire ready = enabled && drive_a && released;
    wire busy = state != WAIT_CMD;
    wire drq = state == DRQ;
    wire index_pulse = ready && rotation < 20'd14000;
    wire [7:0] status = {!ready, write_protect, type_one && head_loaded,
                         record_error, 1'b0, type_one && head == 0,
                         type_one ? index_pulse : drq, busy};
    always @* begin
        case (disk_reg)
            COMMAND: disk_rdata = status;
            TRACK: disk_rdata = track;
            SECTOR: disk_rdata = sector;
            DATA: disk_rdata = data_byte;
            SYSTEM: disk_rdata = {intrq, drq, 6'h3f};
            default: disk_rdata = 8'hff;
        endcase
    end

    // A force interrupt or reset can discard a byte, but its SDRAM
    // response must still be retired before another read is issued.
    assign rd_req = enabled && !media_quiesce && state == FETCH && !pending;
    assign rd_addr = {2'b00, sector_page, position};
    assign idle = !pending && !rd_req;
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n)
            pending <= 1'b0;
        else if (rd_req && rd_accept)
            pending <= 1'b1;
        else if (rd_valid)
            pending <= 1'b0;
    end

    wire write_reg = access && writing;
    wire system_write = write_reg && selected == SYSTEM;
    wire force_irq = write_reg && selected == COMMAND && value[7:4] == 4'hd;
    wire outward = value[6] ? value[5] : step_out;
    wire [7:0] next_head = outward ? (head == 0 ? 8'd0 : head - 8'd1) :
                                    (head == 79 ? 8'd79 : head + 8'd1);
    // 060000 is cylinder 48 in units of 8192 bytes. Cylinder 79 ends
    // exactly at 0fffff. Sector 16 becomes page 15 by modular subtraction.
    wire [11:0] start_page = {head[6:0] + 7'd48, side, sector[3:0] - 4'd1};
    wire valid_sector = track == head && head <= 79 && sector >= 1 && sector <= 16;

    reg [7:0] id_byte;
    always @* begin
        case (position)
            0: id_byte = head;
            1: id_byte = {7'd0, side};
            2: id_byte = {3'd0, id_sector};
            3: id_byte = 8'd1; // 256 bytes
            4: id_byte = id_crc[15:8];
            default: id_byte = id_crc[7:0];
        endcase
    end

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            drive_a <= 1'b1;
            side <= 1'b0;
            released <= 1'b1;
            rotation <= 20'd0;
        end else if (!enabled) begin
            drive_a <= 1'b1;
            side <= 1'b0;
            released <= 1'b1;
            rotation <= 20'd0;
        end else begin
            if (system_write) begin
                drive_a <= value[1:0] == 2'd0;
                side <= !value[4];
                released <= value[2];
            end
            if (ce_cpu)
                rotation <= rotation == 20'd699999 ? 20'd0 : rotation + 20'd1;
        end
    end

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            state <= WAIT_CMD;
            track <= 8'd0;
            head <= 8'd0;
            sector <= 8'd1;
            data_byte <= 8'd0;
            step_out <= 1'b0;
            head_loaded <= 1'b0;
            type_one <= 1'b1;
            write_protect <= 1'b1;
            intrq <= 1'b0;
            record_error <= 1'b0;
            multi <= 1'b0;
            read_address <= 1'b0;
            position <= 8'd0;
            sector_page <= 12'd0;
            delay_ticks <= 7'd0;
            id_sector <= 5'd1;
            id_crc <= 16'd0;
            crc_bits <= 4'd0;
            crc_shift <= 8'd0;
        end else if (!enabled || !released || media_quiesce || (system_write && !value[2])) begin
            state <= WAIT_CMD;
            track <= 8'd0;
            head <= 8'd0;
            sector <= 8'd1;
            data_byte <= 8'd0;
            step_out <= 1'b0;
            head_loaded <= 1'b0;
            type_one <= 1'b1;
            write_protect <= 1'b1;
            intrq <= 1'b0;
            record_error <= 1'b0;
            id_sector <= 5'd1;
        end else if (force_irq || (system_write && busy && value[1:0] != 0)) begin
            state <= WAIT_CMD;
            intrq <= !force_irq || value[3];
            type_one <= 1'b1;
            write_protect <= 1'b1;
            record_error <= 1'b0;
        end else begin
            if (access && !writing && selected == COMMAND)
                intrq <= 1'b0;
            case (state)
                WAIT_CMD: if (write_reg) begin
                    case (selected)
                        TRACK: track <= value;
                        SECTOR: sector <= value;
                        DATA: data_byte <= value;
                        COMMAND: begin
                            intrq <= 1'b0;
                            record_error <= 1'b0;
                            write_protect <= !value[7];
                            type_one <= !value[7];
                            multi <= value[4];
                            read_address <= value[7:4] == 4'hc;
                            position <= 8'd0;
                            delay_ticks <= 7'd112;
                            state <= SETTLE;
                            if (ready && !value[7]) begin
                                head_loaded <= value[3];
                                case (value[6:4])
                                    0: begin
                                        head <= 8'd0;
                                        track <= 8'd0;
                                        step_out <= 1'b1;
                                    end
                                    1: begin
                                        head <= data_byte > 79 ? 8'd79 : data_byte;
                                        track <= data_byte;
                                        step_out <= data_byte < track;
                                        record_error <= value[2] && data_byte > 79;
                                    end
                                    default: begin
                                        step_out <= outward;
                                        head <= next_head;
                                        if (value[4])
                                            track <= next_head;
                                        record_error <= value[2] && !value[4] && track != next_head;
                                    end
                                endcase
                            end else if (ready) begin
                                case (value[7:4])
                                    4'h8, 4'h9: begin
                                        if (valid_sector && (!value[1] || value[3] == side)) begin
                                            sector_page <= start_page;
                                            state <= FETCH;
                                        end else
                                            record_error <= 1'b1;
                                    end
                                    4'hc: begin
                                        // CRC-CCITT after MFM A1 A1 A1 FE.
                                        id_crc <= 16'hb230;
                                        state <= ADDRESS;
                                    end
                                    4'ha, 4'hb, 4'hf: write_protect <= 1'b1;
                                    default: record_error <= 1'b1;
                                endcase
                            end
                        end
                        default: ;
                    endcase
                end
                SETTLE: if (ce_cpu) begin
                    delay_ticks <= delay_ticks - 7'd1;
                    if (delay_ticks == 1) begin
                        state <= WAIT_CMD;
                        intrq <= 1'b1;
                    end
                end
                FETCH: if (rd_req && rd_accept)
                    state <= RESPONSE;
                RESPONSE: if (rd_valid) begin
                    data_byte <= rd_data;
                    crc_bits <= 4'd0;
                    state <= PACE;
                end
                ADDRESS: begin
                    data_byte <= id_byte;
                    crc_shift <= id_byte;
                    crc_bits <= position < 4 ? 4'd8 : 4'd0;
                    state <= PACE;
                end
                PACE: begin
                    // Approximate double-density byte cadence at 3.5 MHz.
                    if (crc_bits != 0) begin
                        id_crc <= {id_crc[14:0], 1'b0} ^
                                  ((id_crc[15] ^ crc_shift[7]) ? 16'h1021 : 16'd0);
                        crc_shift <= {crc_shift[6:0], 1'b0};
                        crc_bits <= crc_bits - 4'd1;
                    end
                    if (ce_cpu) begin
                        delay_ticks <= delay_ticks - 7'd1;
                        if (delay_ticks == 1)
                            state <= DRQ;
                    end
                end
                DRQ: if (access && !writing && selected == DATA) begin
                    position <= position + 8'd1;
                    delay_ticks <= 7'd112;
                    if (read_address) begin
                        if (position == 5) begin
                            id_sector <= id_sector == 16 ? 5'd1 : id_sector + 5'd1;
                            sector <= head;
                            intrq <= 1'b1;
                            state <= WAIT_CMD;
                        end else
                            state <= ADDRESS;
                    end else if (position == 255) begin
                        if (multi)
                            sector <= sector + 8'd1;
                        if (multi && sector < 16) begin
                            sector_page <= sector_page + 12'd1;
                            state <= FETCH;
                        end else begin
                            record_error <= multi;
                            intrq <= 1'b1;
                            state <= WAIT_CMD;
                        end
                    end else
                        state <= FETCH;
                end
                default: state <= WAIT_CMD;
            endcase
        end
    end
endmodule
