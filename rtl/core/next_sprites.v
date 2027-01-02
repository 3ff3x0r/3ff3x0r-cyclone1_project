// Next independent 16x16 sprites. Render the following picture row locally,
// leaving the ULA and Layer 2 SDRAM deadlines independent of sprite count.
module next_sprites (
    input wire clk, input wire run,
    input wire io_we, input wire [15:0] port_addr, input wire [7:0] data,
    input wire nr_we, input wire [7:0] nr_addr, input wire [7:0] nr_data,
    input wire line_start, input wire next_picture, input wire [7:0] next_row,
    input wire [7:0] draw_x, input wire in_picture,
    output wire opaque, output wire [7:0] rgb,
    output reg [7:0] control, output reg [7:0] transparent
);
    reg [13:0] upload;
    reg [6:0] slot;
    reg [2:0] field;
    reg [23:0] partial;
    reg [6:0] fourth;
    reg [6:0] clear_slot;
    reg clearing;
    wire pattern_we = io_we && port_addr[7:0] == 8'h5b;
    wire attr_we = io_we && port_addr[7:0] == 8'h57;
    wire short_end = field == 3 && !data[6];
    wire commit = attr_we && (short_end || field == 4);
    // Store only independent, unscaled descriptors. Unsupported extended
    // modes consume their fifth byte and hide the slot.
    wire [6:0] flags = short_end ? {data[7],data[5:0]} : fourth;
    wire packed4 = !short_end && data[7];
    wire visible = flags[6] && (short_end || ((data[7] || !data[6]) && data[4:1] == 0));
    wire [33:0] descriptor = {visible,packed4,flags[5:0],packed4 && data[6],
                              !short_end && data[0],partial};

    always @(posedge clk) begin
        if (!run) begin
            control <= 0;
            transparent <= 8'he3;
            upload <= 0;
            slot <= 0;
            field <= 0;
            clearing <= 1;
            clear_slot <= 0;
        end else begin
            if (clearing) begin
                clearing <= !(&clear_slot);
                clear_slot <= clear_slot + 1'b1;
            end
            if (nr_we && nr_addr == 8'h15) control <= nr_data;
            if (nr_we && nr_addr == 8'h4b) transparent <= nr_data;
            if (io_we && port_addr == 16'h303b) begin
                upload <= {data[5:0],data[7],7'd0};
                slot <= data[6:0];
                field <= 0;
            end
            if (pattern_we) upload <= upload + 1'b1;
            if (attr_we) begin
                case (field)
                    0: partial[7:0] <= data;
                    1: partial[15:8] <= data;
                    2: partial[23:16] <= data;
                    3: fourth <= {data[7],data[5:0]};
                    default: begin end
                endcase
                field <= commit ? 3'd0 : field + 1'b1;
                if (commit) slot <= slot + 1'b1;
            end
        end
    end

    (* ramstyle = "M4K, no_rw_check" *) reg [33:0] attributes [0:127];
    (* ramstyle = "M4K, no_rw_check" *) reg [8:0] lines [0:511];
    reg [6:0] index;
    reg [33:0] attr;
    reg [7:0] texel;
    reg [8:0] pixel;
    reg bank, ready, prepared, reverse_order;
    reg [7:0] row;
    reg [3:0] column;
    reg [7:0] erase_x;
    localparam IDLE=3'd0, ERASE=3'd1, FETCH=3'd2, CHECK=3'd3, DRAW=3'd4;
    reg [2:0] state;
    wire [8:0] dy = {1'b0,row} - {attr[24],attr[15:8]} + 9'd32;
    wire [8:0] x0 = {attr[16],attr[7:0]} - 9'd32;
    wire [8:0] x = x0 + {5'd0,column};
    wire [3:0] u = column ^ {4{attr[19]}};
    wire [3:0] v = dy[3:0] ^ {4{attr[18]}};
    wire [7:0] offset = attr[17] ? {~u,v} : {v,u};
    wire [13:0] address = {attr[31:26],attr[32] ? {attr[25],offset[7:1]} : offset};
    wire [6:0] step = reverse_order ? 7'h7f : 7'd1;

    always @(posedge clk) begin
        if (clearing || commit)
            attributes[clearing ? clear_slot : slot] <= clearing ? 34'd0 : descriptor;
        if (state == FETCH)
            attr <= attributes[index];
        pixel <= lines[{bank,draw_x}];
    end

    // Split the 16 KiB store so each registered output covers only four
    // M4Ks. Keep the final bank mux off the transparency and colour path.
    reg [13:0] read_addr;
    reg [2:0] read_bank;
    wire [63:0] bank_data;
    genvar k;
    generate
        for (k = 0; k < 8; k = k + 1) begin : pattern_bank
            (* ramstyle = "M4K, no_rw_check" *) reg [7:0] bytes [0:2047];
            (* preserve *) reg [7:0] q;
            always @(posedge clk) begin
                if (pattern_we && upload[13:11] == k)
                    bytes[upload[10:0]] <= data;
                q <= bytes[read_addr[10:0]];
            end
            assign bank_data[8*k +: 8] = q;
        end
    endgenerate

    // Each request carries its coordinates and format through the address,
    // synchronous RAM and bank-select stages. Drain before swapping banks.
    reg [2:0] valid, low, narrow;
    reg [3:0] palette0, palette1, palette;
    reg [7:0] dest0, dest1, dest;
    wire [3:0] nibble = (low[2] || !narrow[2]) ? texel[3:0] : texel[7:4];
    wire [3:0] high = palette + (narrow[2] ? 4'd0 : texel[7:4]);
    wire ink = narrow[2] ? nibble != transparent[3:0] : texel != transparent;
    wire erase = state == ERASE;
    wire [8:0] write_addr = {~bank,erase ? erase_x : dest};
    always @(posedge clk) begin
        read_addr <= address;
        read_bank <= read_addr[13:11];
        texel <= bank_data[{read_bank,3'b000} +: 8];
        valid <= (!run || line_start) ? 3'b000 : {valid[1:0],state == DRAW && !x[8]};
        low <= {low[1:0],offset[0]};
        narrow <= {narrow[1:0],attr[32]};
        dest0 <= x[7:0];
        dest1 <= dest0;
        dest <= dest1;
        palette0 <= attr[23:20];
        palette1 <= palette0;
        palette <= palette1;
        if (erase || (valid[2] && ink))
            lines[write_addr] <= erase ? 9'd0 : {1'b1,high,nibble};
    end

    always @(posedge clk) begin
        if (!run) begin
            state <= IDLE;
            bank <= 0;
            ready <= 0;
            prepared <= 0;
        end else if (line_start) begin
            bank <= ~bank;
            ready <= prepared;
            prepared <= next_picture && control[0] && !clearing;
            state <= next_picture && control[0] && !clearing ? ERASE : IDLE;
            row <= next_row;
            erase_x <= 0;
            reverse_order <= control[6];
            index <= control[6] ? 7'd127 : 7'd0;
        end else begin
            case (state)
                ERASE: begin
                    erase_x <= erase_x + 1'b1;
                    if (&erase_x) state <= FETCH;
                end
                // RAM samples the current index here. If a concurrent 0x0057
                // write hits the same slot, stay in FETCH for 1 cycle to re-read
                // the committed word cleanly (avoids M4K no_rw_check race with
                // zero mux delay on the M4K output).
                FETCH: begin
                    if (!clearing && commit && (slot == index)) begin
                        state <= FETCH;
                    end else begin
                        index <= index + step;
                        state <= CHECK;
                    end
                end
                CHECK: begin
                    column <= 0;
                    if (attr[33] && dy[8:4] == 0)
                        state <= DRAW;
                    else
                        state <= index == (reverse_order ? 7'd127 : 7'd0) ? IDLE : FETCH;
                end
                DRAW: begin
                    column <= column + 1'b1;
                    if (&column)
                        state <= index == (reverse_order ? 7'd127 : 7'd0) ? IDLE : FETCH;
                end
                default: state <= IDLE;
            endcase
        end
    end
    assign opaque = run && control[0] && ready && in_picture && pixel[8];
    assign rgb = pixel[7:0];
endmodule
