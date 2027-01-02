// Compact ZX Spectrum Next Copper coprocessor (NextREG 0x60-0x63).
// 512 x 16-bit instruction RAM (2 M4Ks on Cyclone I EP1C12).
// Instruction format:
//   WAIT: 16'b1_hhhhhh_vvvvvvvvv  (wait until line > v or (line == v && x >= h*8))
//         16'hFFFF                (halt until next frame start if mode == 2'b11)
//   MOVE: 16'b0_rrrrrrr_dddddddd  (write d to NextREG r; 0x0000 is NOP)
module next_copper (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       run,
    input  wire       nr_we,
    input  wire [7:0] nr_addr,
    input  wire [7:0] nr_data,
    input  wire [7:0] selected,
    output reg  [7:0] readback,
    input  wire       frame_start,
    input  wire [8:0] ula_y,
    input  wire [9:0] ula_x,
    input  wire       nr_busy,
    output reg        cop_we,
    output reg  [7:0] cop_reg,
    output reg  [7:0] cop_val
);
    (* ramstyle = "M4K, no_rw_check" *) reg [15:0] prog [0:511];

    reg [9:0]  wr_addr;
    reg [7:0]  wr_hi;
    reg [1:0]  mode;
    reg [8:0]  pc;
    reg        halted;
    reg [1:0]  state; // 0 = FETCH, 1 = DECODE, 2 = EXEC
    reg [15:0] insn;
    reg [15:0] insn_r;
    reg        insn_halt_r;
    reg        wait_met_r;

    wire running = run && (mode != 2'b00);
    wire data_wr = run && nr_we && (nr_addr == 8'h60 || nr_addr == 8'h63);
    wire [15:0] wr_word = {wr_hi, nr_data};

    wire [8:0] wait_v = insn_r[8:0];
    wire [9:0] wait_x = {1'b0, insn_r[14:9], 3'b000};
    wire wait_met = (ula_y > wait_v) || ((ula_y == wait_v) && (ula_x >= wait_x));

    always @* begin
        case (selected)
            8'h61:   readback = wr_addr[7:0];
            8'h62:   readback = {mode, 4'd0, wr_addr[9:8]};
            default: readback = 8'h00;
        endcase
    end

    // Register M4K output before decode/compare to keep 85.9 MHz timing clean.
    always @(posedge clk) begin
        if (data_wr && wr_addr[0])
            prog[wr_addr[9:1]] <= wr_word;
        insn <= prog[pc];
        insn_r <= insn;
        insn_halt_r <= (insn_r == 16'hffff);
        wait_met_r <= wait_met;
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_addr <= 10'd0;
            wr_hi   <= 8'd0;
            mode    <= 2'b00;
            pc      <= 9'd0;
            halted  <= 1'b0;
            state   <= 2'd0;
            cop_we  <= 1'b0;
            cop_reg <= 8'd0;
            cop_val <= 8'd0;
        end else if (!run) begin
            wr_addr <= 10'd0;
            wr_hi   <= 8'd0;
            mode    <= 2'b00;
            pc      <= 9'd0;
            halted  <= 1'b0;
            state   <= 2'd0;
            cop_we  <= 1'b0;
        end else begin
            cop_we <= 1'b0;

            if (nr_we) begin
                case (nr_addr)
                    8'h60, 8'h63: begin
                        if (!wr_addr[0])
                            wr_hi <= nr_data;
                        wr_addr <= wr_addr + 10'd1;
                    end
                    8'h61: wr_addr[7:0] <= nr_data;
                    8'h62: begin
                        mode         <= nr_data[7:6];
                        wr_addr[9:8] <= nr_data[1:0];
                        if (nr_data[7:6] == 2'b01 || nr_data[7:6] == 2'b11) begin
                            pc     <= 9'd0;
                            halted <= 1'b0;
                            state  <= 2'd0;
                        end else if (nr_data[7:6] == 2'b00) begin
                            halted <= 1'b0;
                            state  <= 2'd0;
                        end
                    end
                    default: ;
                endcase
            end else if (frame_start && mode == 2'b11) begin
                pc     <= 9'd0;
                halted <= 1'b0;
                state  <= 2'd0;
            end else if (running && !halted) begin
                case (state)
                    2'd0: state <= 2'd1; // FETCH: M4K outputs insn
                    2'd1: state <= 2'd2; // LATCH: insn_r holds prog[pc]
                    2'd2: state <= 2'd3; // COMPARE: insn_halt_r & wait_met_r latch from insn_r
                    2'd3: begin          // EXEC: act purely on registered flags
                        if (insn_halt_r) begin
                            halted <= 1'b1;
                        end else if (insn_r[15]) begin
                            if (wait_met_r) begin
                                pc    <= pc + 9'd1;
                                state <= 2'd0;
                            end
                        end else if (!nr_busy) begin
                            if (insn_r[14:8] != 7'd0) begin
                                cop_we  <= 1'b1;
                                cop_reg <= {1'b0, insn_r[14:8]};
                                cop_val <= insn_r[7:0];
                            end
                            pc    <= pc + 9'd1;
                            state <= 2'd0;
                        end
                    end
                    default: state <= 2'd0;
                endcase
            end
        end
    end
endmodule
