// ZX Spectrum Next Z80-DMA (zxnDMA, ports 6Bh / 0Bh) engine.
//
// Supports WR0-WR6 programming, memory<->memory and memory<->I/O block
// transfers with increment/decrement/fixed Port A & Port B addressing,
// and status/counter/address readback. Runs as a clean bus master through
// core_subsystem's existing MMU + registered SDRAM request pipeline (0 M4Ks).
module z80_dma (
    input  wire        clk_sys,
    input  wire        rst_n,
    input  wire        run,

    input  wire        port_we,
    input  wire        port_re,
    input  wire [7:0]  port_wdata,
    output reg  [7:0]  port_rdata,

    output reg         dma_active,
    input  wire        dma_bus_grant,
    output reg         dma_mem_req,
    output reg  [15:0] dma_mem_addr,
    output reg         dma_mem_we,
    output reg  [7:0]  dma_mem_wdata,
    input  wire        dma_mem_accept,
    input  wire        dma_mem_rvalid,
    input  wire [7:0]  dma_mem_rdata,

    output reg         dma_io_we,
    output reg         dma_io_re,
    output reg  [15:0] dma_io_addr,
    output reg  [7:0]  dma_io_wdata,
    input  wire [7:0]  dma_io_rdata
);
    // Register programming follow-byte queue (bitmask of pending follow bytes).
    // Bit 0: A_lo, 1: A_hi, 2: Len_lo, 3: Len_hi, 4: B_lo, 5: B_hi,
    // 6: wr1_timing, 7: wr2_timing, 8: wr2_prescaler, 9: wr3_mask, 10: wr3_match, 11: rd_mask
    reg [11:0] follow;
    reg        dir_a_to_b;
    reg        port_a_io, port_b_io;
    reg [1:0]  port_a_mode, port_b_mode; // 00=dec, 01=inc, 10/11=fixed
    reg        auto_restart;
    reg [1:0]  dma_mode;        // WR4[6:5]: 00=byte, 01=continuous, 10=burst
    reg [7:0]  prescaler;       // WR2 prescaler byte
    reg [14:0] pace_cnt;        // pacing countdown between bytes/blocks
    reg        restart_pending; // yields bus between auto-restart blocks
    reg [15:0] start_a, start_b, block_len;
    reg [15:0] cur_a, cur_b, counter;
    reg        at_end;
    reg [6:0]  read_mask;
    reg [2:0]  read_ptr;
    reg        rd_pending_mem;
    reg [7:0]  xfer_byte;

    localparam [2:0] XFER_IDLE         = 3'd0,
                     XFER_WAIT_BUS     = 3'd1,
                     XFER_READ_REQ     = 3'd2,
                     XFER_READ_WAIT    = 3'd3,
                     XFER_READ_IO_WAIT = 3'd7,
                     XFER_WRITE_REQ    = 3'd4,
                     XFER_WRITE_WAIT   = 3'd5,
                     XFER_STEP         = 3'd6;
    reg [2:0] xfer_state;

    wire        src_is_io = dir_a_to_b ? port_a_io : port_b_io;
    wire        dst_is_io = dir_a_to_b ? port_b_io : port_a_io;
    wire [15:0] src_addr  = dir_a_to_b ? cur_a : cur_b;
    wire [15:0] dst_addr  = dir_a_to_b ? cur_b : cur_a;

    wire [7:0] status_byte = {2'b00, !at_end, 4'b1111, at_end};

    always @* begin
        case (read_ptr)
            3'd0:    port_rdata = status_byte;
            3'd1:    port_rdata = counter[7:0];
            3'd2:    port_rdata = counter[15:8];
            3'd3:    port_rdata = cur_a[7:0];
            3'd4:    port_rdata = cur_a[15:8];
            3'd5:    port_rdata = cur_b[7:0];
            3'd6:    port_rdata = cur_b[15:8];
            default: port_rdata = status_byte;
        endcase
    end

    // Priority encoder for the seven readback fields. The existing engine
    // defaults to status (slot zero) if no other field is enabled.
    function [2:0] first_field;
        input [6:0] mask;
        begin
            casez (mask)
                7'b??????1: first_field = 3'd0;
                7'b?????10: first_field = 3'd1;
                7'b????100: first_field = 3'd2;
                7'b???1000: first_field = 3'd3;
                7'b??10000: first_field = 3'd4;
                7'b?100000: first_field = 3'd5;
                7'b1000000: first_field = 3'd6;
                default:    first_field = 3'd0;
            endcase
        end
    endfunction
    // Check fields above the current slot, then wrap to lower slots. Exclude
    // the current slot even on wrap to retain the original sparse-mask
    // behaviour. Both mask load and A7 restart begin after slot six.
    // Share one encoder across all three operations.
    wire mask_load = port_we && follow == 12'h800;
    wire mask_restart = port_we && follow == 12'd0 && port_wdata == 8'ha7;
    wire [6:0] higher = read_mask & (7'h7e << read_ptr);
    wire [6:0] lower = read_mask & ~(7'h7f << read_ptr);
    wire [6:0] eligible = mask_load    ? {1'b0,port_wdata[5:0]} :
                          mask_restart ? {1'b0,read_mask[5:0]} :
                          (|higher)    ? higher : lower;
    wire [2:0] next_field = first_field(eligible);

    // Bit 1 freezes a port. Otherwise bit 0 selects +1 or -1 modulo 65536.
    wire [15:0] step_a = port_a_mode[0] ? 16'd1 : 16'hffff;
    wire [15:0] step_b = port_b_mode[0] ? 16'd1 : 16'hffff;

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            follow         <= 12'd0;
            dir_a_to_b     <= 1'b1;
            port_a_io      <= 1'b0;
            port_b_io      <= 1'b0;
            port_a_mode    <= 2'b01;
            port_b_mode    <= 2'b01;
            auto_restart   <= 1'b0;
            start_a        <= 16'd0;
            start_b        <= 16'd0;
            block_len      <= 16'd0;
            cur_a          <= 16'd0;
            cur_b          <= 16'd0;
            counter        <= 16'd0;
            at_end         <= 1'b0;
            read_mask      <= 7'h7f;
            read_ptr       <= 3'd0;
            rd_pending_mem <= 1'b0;
            xfer_byte      <= 8'd0;
            xfer_state     <= XFER_IDLE;
            dma_active     <= 1'b0;
            dma_mem_req    <= 1'b0;
            dma_mem_addr   <= 16'd0;
            dma_mem_we     <= 1'b0;
            dma_mem_wdata  <= 8'd0;
            dma_io_we      <= 1'b0;
            dma_io_addr    <= 16'd0;
            dma_io_wdata   <= 8'd0;
        end else if (!run) begin
            follow         <= 12'd0;
            dir_a_to_b     <= 1'b1;
            port_a_io      <= 1'b0;
            port_b_io      <= 1'b0;
            port_a_mode    <= 2'b01;
            port_b_mode    <= 2'b01;
            auto_restart    <= 1'b0;
            dma_mode        <= 2'b01;
            prescaler       <= 8'd0;
            pace_cnt        <= 15'd0;
            restart_pending <= 1'b0;
            start_a         <= 16'd0;
            start_b         <= 16'd0;
            block_len       <= 16'd0;
            cur_a           <= 16'd0;
            cur_b           <= 16'd0;
            counter         <= 16'd0;
            at_end          <= 1'b0;
            read_mask       <= 7'h7f;
            read_ptr        <= 3'd0;
            rd_pending_mem  <= 1'b0;
            xfer_state      <= XFER_IDLE;
            dma_active      <= 1'b0;
            dma_mem_req     <= 1'b0;
            dma_io_we       <= 1'b0;
            dma_io_re       <= 1'b0;
        end else begin
            dma_io_we <= 1'b0;
            dma_io_re <= 1'b0;
            if (pace_cnt != 15'd0)
                pace_cnt <= pace_cnt - 15'd1;
            else if (restart_pending) begin
                restart_pending <= 1'b0;
                dma_active      <= 1'b1;
                xfer_state      <= XFER_WAIT_BUS;
            end

            if (port_re)
                read_ptr <= next_field;

            // CPU register programming (WR0-WR6)
            if (port_we) begin
                if (follow != 12'd0) begin
                    if (follow[0]) begin
                        start_a[7:0]  <= port_wdata;
                        follow[0]     <= 1'b0;
                    end else if (follow[1]) begin
                        start_a[15:8] <= port_wdata;
                        follow[1]     <= 1'b0;
                    end else if (follow[2]) begin
                        block_len[7:0] <= port_wdata;
                        follow[2]      <= 1'b0;
                    end else if (follow[3]) begin
                        block_len[15:8] <= port_wdata;
                        follow[3]       <= 1'b0;
                    end else if (follow[4]) begin
                        start_b[7:0]  <= port_wdata;
                        follow[4]     <= 1'b0;
                    end else if (follow[5]) begin
                        start_b[15:8] <= port_wdata;
                        follow[5]     <= 1'b0;
                    end else if (follow[6]) begin
                        follow[6] <= 1'b0;
                    end else if (follow[7]) begin
                        follow[7] <= 1'b0;
                        if (port_wdata[5])
                            follow[8] <= 1'b1; // WR2 prescaler follows
                    end else if (follow[8]) begin
                        prescaler <= port_wdata;
                        follow[8] <= 1'b0;
                    end else if (follow[9]) begin
                        follow[9] <= 1'b0;
                    end else if (follow[10]) begin
                        follow[10] <= 1'b0;
                    end else if (follow[11]) begin
                        read_mask  <= port_wdata[6:0];
                        read_ptr   <= next_field;
                        follow[11] <= 1'b0;
                    end
                end else if (!port_wdata[7]) begin
                    if (port_wdata[1:0] != 2'b00) begin
                        // WR0: direction + optional Port A start + Block length
                        dir_a_to_b <= port_wdata[2];
                        follow[3:0] <= port_wdata[6:3];
                    end else if (port_wdata[2]) begin
                        // WR1: Port A config
                        port_a_io   <= port_wdata[3];
                        port_a_mode <= port_wdata[5:4];
                        follow[6]   <= port_wdata[6];
                    end else begin
                        // WR2: Port B config
                        port_b_io   <= port_wdata[3];
                        port_b_mode <= port_wdata[5:4];
                        follow[7]   <= port_wdata[6];
                    end
                end else begin
                    case (port_wdata[1:0])
                        2'b00: begin
                            // WR3: mask/match
                            follow[9]  <= port_wdata[3];
                            follow[10] <= port_wdata[4];
                        end
                        2'b01: begin
                            // WR4: mode + Port B start
                            dma_mode    <= port_wdata[6:5];
                            follow[5:4] <= port_wdata[3:2];
                        end
                        2'b10: begin
                            // WR5: auto-restart
                            auto_restart <= port_wdata[5];
                        end
                        default: begin
                            // WR6: commands
                            case (port_wdata)
                                8'hc3: begin // Reset
                                    follow          <= 12'd0;
                                    dir_a_to_b      <= 1'b1;
                                    port_a_io       <= 1'b0;
                                    port_b_io       <= 1'b0;
                                    port_a_mode     <= 2'b01;
                                    port_b_mode     <= 2'b01;
                                    auto_restart    <= 1'b0;
                                    dma_mode        <= 2'b01;
                                    prescaler       <= 8'd0;
                                    pace_cnt        <= 15'd0;
                                    restart_pending <= 1'b0;
                                    dma_active      <= 1'b0;
                                    dma_mem_req     <= 1'b0;
                                    dma_io_we       <= 1'b0;
                                    dma_io_re       <= 1'b0;
                                    rd_pending_mem  <= 1'b0;
                                    xfer_state      <= XFER_IDLE;
                                    read_mask       <= 7'h7f;
                                    read_ptr        <= 3'd0;
                                    at_end          <= 1'b0;
                                end
                                8'hcf: begin // Load
                                    cur_a   <= start_a;
                                    cur_b   <= start_b;
                                    counter <= 16'd0;
                                    at_end  <= 1'b0;
                                end
                                8'hd3: begin // Continue
                                    counter <= 16'd0;
                                    at_end  <= 1'b0;
                                end
                                8'h87: begin // Enable DMA
                                    restart_pending <= 1'b0;
                                    pace_cnt        <= 15'd0;
                                    dma_active      <= 1'b1;
                                    xfer_state      <= XFER_WAIT_BUS;
                                    at_end          <= 1'b0;
                                end
                                8'h83: begin // Disable DMA
                                    restart_pending <= 1'b0;
                                    pace_cnt        <= 15'd0;
                                    dma_active      <= 1'b0;
                                    xfer_state      <= XFER_IDLE;
                                end
                                8'hbf: begin // Read Status Byte
                                    read_mask <= 7'h01;
                                    read_ptr  <= 3'd0;
                                end
                                8'hbb: begin // Read Mask Follows
                                    follow[11] <= 1'b1;
                                end
                                8'ha7: begin // Initialize Read Sequence
                                    read_ptr <= next_field;
                                end
                                default: ;
                            endcase
                        end
                    endcase
                end
            end

            // DMA transfer state machine
            case (xfer_state)
                XFER_IDLE: begin
                    dma_mem_req    <= 1'b0;
                    rd_pending_mem <= 1'b0;
                end
                XFER_WAIT_BUS: begin
                    if (dma_bus_grant)
                        xfer_state <= XFER_READ_REQ;
                end
                XFER_READ_REQ: begin
                    if (src_is_io) begin
                        dma_io_re   <= 1'b1;
                        dma_io_addr <= src_addr;
                        xfer_state  <= XFER_READ_IO_WAIT;
                    end else begin
                        dma_mem_req  <= 1'b1;
                        dma_mem_we   <= 1'b0;
                        dma_mem_addr <= src_addr;
                        xfer_state   <= XFER_READ_WAIT;
                    end
                end
                XFER_READ_IO_WAIT: begin
                    xfer_byte  <= dma_io_rdata;
                    xfer_state <= XFER_WRITE_REQ;
                end
                XFER_READ_WAIT: begin
                    if (dma_mem_req && dma_mem_accept) begin
                        dma_mem_req    <= 1'b0;
                        rd_pending_mem <= 1'b1;
                    end
                    if (rd_pending_mem && dma_mem_rvalid) begin
                        rd_pending_mem <= 1'b0;
                        xfer_byte      <= dma_mem_rdata;
                        xfer_state     <= XFER_WRITE_REQ;
                    end
                end
                XFER_WRITE_REQ: begin
                    if (dst_is_io) begin
                        dma_io_we    <= 1'b1;
                        dma_io_addr  <= dst_addr;
                        dma_io_wdata <= xfer_byte;
                        xfer_state   <= XFER_STEP;
                    end else begin
                        dma_mem_req   <= 1'b1;
                        dma_mem_we    <= 1'b1;
                        dma_mem_addr  <= dst_addr;
                        dma_mem_wdata <= xfer_byte;
                        xfer_state    <= XFER_WRITE_WAIT;
                    end
                end
                XFER_WRITE_WAIT: begin
                    if (dma_mem_req && dma_mem_accept) begin
                        dma_mem_req <= 1'b0;
                        xfer_state  <= XFER_STEP;
                    end
                end
                XFER_STEP: begin
                    if (!port_a_mode[1])
                        cur_a <= cur_a + step_a;
                    if (!port_b_mode[1])
                        cur_b <= cur_b + step_b;
                    counter <= counter + 16'd1;
                    if (counter + 16'd1 == block_len) begin
                        if (auto_restart) begin
                            // Yield bus between blocks so CPU can execute and issue 83h/C3h.
                            cur_a           <= start_a;
                            cur_b           <= start_b;
                            counter         <= 16'd0;
                            dma_active      <= 1'b0;
                            restart_pending <= 1'b1;
                            pace_cnt        <= 15'd64;
                            xfer_state      <= XFER_IDLE;
                        end else begin
                            at_end     <= 1'b1;
                            dma_active <= 1'b0;
                            xfer_state <= XFER_IDLE;
                        end
                    end else if (dma_mode == 2'b00) begin
                        // Byte mode: yield bus between individual bytes.
                        dma_active      <= 1'b0;
                        restart_pending <= 1'b1;
                        pace_cnt        <= 15'd16;
                        xfer_state      <= XFER_IDLE;
                    end else if (dma_mode == 2'b10 && prescaler != 8'd0) begin
                        // Burst mode with prescaler pacing.
                        dma_active      <= 1'b0;
                        restart_pending <= 1'b1;
                        pace_cnt        <= {prescaler, 7'd0};
                        xfer_state      <= XFER_IDLE;
                    end else begin
                        xfer_state <= XFER_READ_REQ;
                    end
                end
                default: xfer_state <= XFER_IDLE;
            endcase
        end
    end
endmodule
