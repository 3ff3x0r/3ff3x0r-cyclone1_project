// Fetch both Spectrum screens one raster ahead. Bitmap rows alternate on
// Y[0]. Attributes alternate on Y[3] and are reused for eight raster lines.
// Physical address bits select the slot directly, even on a 7FFD bank flip.
module screen_scanline (
    input  wire        clk_sys, rst_n,
    input  wire        enable, line_start, next_picture,
    input  wire [7:0]  next_row,
    output reg         fetch_req,
    output wire [21:0] fetch_addr,
    input  wire        fetch_accept, fetch_valid,
    input  wire [15:0] fetch_data,
    output wire        idle,

    input  wire        write_commit,
    input  wire [21:0] write_addr,
    input  wire [7:0]  write_data,
    input  wire        screen_rd_req, screen_rd_bank7,
    input  wire [12:0] screen_rd_offset,
    output reg         screen_rd_valid,
    output reg  [7:0]  screen_rd_data
);
    // One pass over bitmap 5/7, then (at a character boundary) attrs 5/7.
    // Register raster inputs before they reach the shared SDRAM address mux.
    reg launch, pending;
    reg [7:0] row;
    reg [5:0] word_index;
    wire attr = word_index[5];
    wire bank7 = word_index[4];
    wire [7:0] page = attr ? {3'b110, row[7:3]} : {row[7:6], row[2:0], row[5:3]};
    assign fetch_addr = {6'd1, bank7, 2'b10, page, word_index[3:0], 1'b0};
    wire last_word = (&word_index[4:0]) && (attr || |row[2:0]);
    assign idle = !pending && !fetch_req;

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            launch <= 1'b0;
            fetch_req <= 1'b0;
            pending <= 1'b0;
            word_index <= 6'd0;
        end else begin
            launch <= enable && line_start && next_picture;
            if (fetch_req && fetch_accept) begin
                pending <= 1'b1;
                fetch_req <= 1'b0;
            end else if (!enable) begin
                fetch_req <= 1'b0;
            end else if (launch && idle) begin
                word_index <= 6'd0;
                fetch_req <= 1'b1;
            end
            if (fetch_valid) begin
                pending <= 1'b0;
                word_index <= word_index + 1'b1;
                fetch_req <= enable && !last_word;
            end
        end
    end

    // Tag the two resident 32-byte rows of each type. Committed CPU, DMA
    // and loader writes patch either slot, including partially filled rows.
    reg [6:0] bitmap_even, bitmap_odd;
    reg [3:0] attr_even, attr_odd;
    always @(posedge clk_sys) begin
        if (line_start)
            row <= next_row;
        if (launch && idle) begin
            if (row[0])
                bitmap_odd <= {row[7:6], row[2:1], row[5:3]};
            else
                bitmap_even <= {row[7:6], row[2:1], row[5:3]};
            if (row[2:0] == 0) begin
                if (row[3])
                    attr_odd <= row[7:4];
                else
                    attr_even <= row[7:4];
            end
        end
    end
    wire screen_write = write_commit && write_addr[21:16] == 6'd1 &&
                        write_addr[14:13] == 2'b10;
    wire write_attr = write_addr[12:10] == 3'b110;
    wire bitmap_hit = {write_addr[12:9], write_addr[7:5]} ==
                      (write_addr[8] ? bitmap_odd : bitmap_even);
    wire attr_hit = write_addr[9:6] == (write_addr[5] ? attr_odd : attr_even);
    wire patch_byte = screen_write && (write_attr ? attr_hit : bitmap_hit);
    wire [7:0] patch_index = {write_addr[15], write_attr,
                              write_attr ? write_addr[5] : write_addr[8], write_addr[4:0]};

    // One 256x8 M4K. The closed-page controller cannot commit a write
    // during a read return or the following cycle, so serialize both lanes.
    reg high_pending;
    reg [7:0] high_byte;
    reg [6:0] fill_index;
    wire [6:0] low_index = {bank7, attr, attr ? row[3] : row[0], word_index[3:0]};
    always @(posedge clk_sys) begin
        high_byte <= fetch_data[15:8];
        fill_index <= low_index;
    end
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n)
            high_pending <= 1'b0;
        else
            high_pending <= fetch_valid;
    end
    wire [7:0] wr_index = fetch_valid ? {low_index, 1'b0} :
                          high_pending ? {fill_index, 1'b1} : patch_index;
    wire [7:0] wr_byte = fetch_valid ? fetch_data[7:0] :
                         high_pending ? high_byte : write_data;
    wire wr_en = fetch_valid || high_pending || patch_byte;
    wire rd_attr = screen_rd_offset[12:10] == 3'b110;
    wire [7:0] rd_index = {screen_rd_bank7, rd_attr,
                           rd_attr ? screen_rd_offset[5] : screen_rd_offset[8],
                           screen_rd_offset[4:0]};
    (* ramstyle = "M4K, no_rw_check" *) reg [7:0] bytes [0:255];
    reg [7:0] q, bypass;
    reg forward_byte, sampled;
    always @(posedge clk_sys) begin
        if (wr_en)
            bytes[wr_index] <= wr_byte;
        q <= bytes[rd_index];
        forward_byte <= wr_en && wr_index == rd_index;
        bypass <= wr_byte;
        screen_rd_data <= forward_byte ? bypass : q;
    end
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            sampled <= 1'b0;
            screen_rd_valid <= 1'b0;
        end else begin
            sampled <= screen_rd_req && screen_rd_offset < 13'd6912;
            screen_rd_valid <= sampled;
        end
    end
endmodule
