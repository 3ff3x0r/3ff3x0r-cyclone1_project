module screen_mirror (
    input  wire        clk_sys,
    input  wire        rst_n,
    input  wire        write_commit,
    input  wire [21:0] write_addr,
    input  wire [7:0]  write_data,
    input  wire        screen_rd_req,
    input  wire        screen_rd_bank7,
    input  wire [12:0] screen_rd_offset,
    output reg         screen_rd_valid,
    output reg  [7:0]  screen_rd_data
);
    localparam [12:0] SCREEN_BYTES = 13'd6912;

    wire write_bank7 = (write_addr[21:14] == 8'd7);
    wire write_bank5 = (write_addr[21:14] == 8'd5);
    wire mirror_write = write_commit && (write_bank5 || write_bank7)
        && (write_addr[13:0] < {1'b0, SCREEN_BYTES});
    wire mirror_read = screen_rd_req && (screen_rd_offset < SCREEN_BYTES);

    // Pack bank 7 immediately after bank 5. The offset is 27 * 256,
    // so block 13 holds 256 bytes from each bank at the join. The
    // remaining blocks use all 512 bytes for one bank or the other.
    wire [5:0] write_page = {1'b0, write_addr[12:8]} + (write_bank7 ? 6'd27 : 6'd0);
    wire [5:0] read_page = {1'b0, screen_rd_offset[12:8]} + (screen_rd_bank7 ? 6'd27 : 6'd0);
    wire [8:0] write_index = {write_page[0], write_addr[7:0]};
    wire [8:0] read_index = {read_page[0], screen_rd_offset[7:0]};

    wire forward_write = mirror_read && mirror_write
        && (screen_rd_bank7 == write_bank7)
        && ({1'b0, screen_rd_offset} == write_addr[13:0]);
    reg       read_sampled, read_sampled_d2;
    reg       forwarded, forwarded_d2;
    reg [7:0] forwarded_data, forwarded_data_d2;
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            read_sampled    <= 1'b0;
            read_sampled_d2 <= 1'b0;
            screen_rd_valid <= 1'b0;
            forwarded       <= 1'b0;
            forwarded_d2    <= 1'b0;
        end else begin
            read_sampled    <= mirror_read;
            read_sampled_d2 <= read_sampled;
            screen_rd_valid <= read_sampled_d2;
            forwarded       <= forward_write;
            forwarded_d2    <= forwarded;
        end
    end

    // The collision flag qualifies this sample on the read response edge.
    always @(posedge clk_sys) begin
        forwarded_data    <= write_data;
        forwarded_data_d2 <= forwarded_data;
    end

    reg [4:0] read_block;
    reg [1:0] read_grp_d2;
    always @(posedge clk_sys) begin
        if (mirror_read)
            read_block <= read_page[5:1];
        read_grp_d2 <= read_block[4:3];
    end

    wire [27*8-1:0] block_data;
    genvar block_number;
    generate
        for (block_number = 0; block_number < 27; block_number = block_number + 1) begin : blocks
            localparam [4:0] BLOCK_NUMBER = block_number;
            wire enable_write = mirror_write && (write_page[5:1] == BLOCK_NUMBER);
            // One Cyclone I M4K per array. The external byte bypass defines
            // the mixed-port collision result. Guest initialization writes
            // both mirrors through the normal commit path.
            (* ramstyle = "M4K, no_rw_check" *) reg [7:0] bytes [0:511];
            reg [7:0] read_byte;

            always @(posedge clk_sys) begin
                if (enable_write)
                    bytes[write_index] <= write_data;
                read_byte <= bytes[read_index];
            end

            assign block_data[block_number*8 +: 8] = read_byte;
        end
    endgenerate

    // Two-stage 4-group pipelined M4K read mux (8+8+8+3 blocks -> 4x8 FFs -> 4:1)
    // so the 27-M4K read path closes comfortably at 85.9 MHz on Cyclone I.
    reg [7:0] grp0_data, grp1_data, grp2_data, grp3_data;
    always @(posedge clk_sys) begin
        grp0_data <= block_data[{2'd0, read_block[2:0]}*8 +: 8];
        grp1_data <= block_data[{2'd1, read_block[2:0]}*8 +: 8];
        grp2_data <= block_data[{2'd2, read_block[2:0]}*8 +: 8];
        case (read_block[1:0])
            2'd0:    grp3_data <= block_data[24*8 +: 8];
            2'd1:    grp3_data <= block_data[25*8 +: 8];
            default: grp3_data <= block_data[26*8 +: 8];
        endcase
    end

    reg [7:0] mux_data;
    always @* begin
        case (read_grp_d2)
            2'd0:    mux_data = grp0_data;
            2'd1:    mux_data = grp1_data;
            2'd2:    mux_data = grp2_data;
            default: mux_data = grp3_data;
        endcase
    end

    // Sample the selected byte after the 2-stage M4K mux. Valid and the collision
    // bypass refer to the same request, including back-to-back reads.
    always @(posedge clk_sys)
        screen_rd_data <= forwarded_d2 ? forwarded_data_d2 : mux_data;
endmodule
