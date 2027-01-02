// 40x32 Next tilemap, cropped to the central 256x192 picture. Fetch 33
// cells for fine scrolling. The other bank remains readable throughout.
module next_tilemap (
    input wire clk, input wire rst_n, input wire run, input wire pause,
    input wire nr_we, input wire [7:0] nr_addr, input wire [7:0] nr_data,
    input wire [7:0] selected, output reg [7:0] readback,
    input wire line_start, input wire next_picture, input wire [7:0] next_row,
    input wire [7:0] draw_x, input wire in_picture,
    output reg req, output reg [21:0] addr, input wire accept,
    input wire valid, input wire [15:0] data, output wire idle,
    output wire opaque, output wire over_ula, output wire [7:0] rgb,
    output wire [8:0] rgb9
);
    reg [7:0] control, default_attr, scroll_y;
    reg [9:0] scroll_x;
    reg [6:0] map_base, pattern_base;
    reg [3:0] transparent;
    reg [7:0] text_key;
    reg [7:0] palette_ctrl, palette_index, first_color;
    reg second;
    wire tile_palette = palette_ctrl[5:4] == 2'b11;
    wire color_write = nr_we && (nr_addr == 8'h41 || (nr_addr == 8'h44 && second));
    wire [7:0] color_rgb332 = nr_addr == 8'h41 ? nr_data : first_color;
    wire color_b0 = nr_addr == 8'h41 ? nr_data[1] : nr_data[0];
    // Store GGGRRRBBB so 9-bit scanout matches video_scandoubler directly.
    wire [8:0] color_value = {color_rgb332[4:2], color_rgb332[7:5], color_rgb332[1:0], color_b0};
    always @* begin
        case (selected)
            8'h2f: readback = {6'b0,scroll_x[9:8]};
            8'h30: readback = scroll_x[7:0];
            8'h31: readback = scroll_y;
            8'h40: readback = palette_index;
            8'h43: readback = palette_ctrl;
            8'h4c: readback = {4'b0,transparent};
            8'h6b: readback = control;
            8'h6c: readback = default_attr;
            8'h6e: readback = {map_base[6],1'b0,map_base[5:0]};
            8'h6f: readback = {pattern_base[6],1'b0,pattern_base[5:0]};
            default: readback = 0;
        endcase
    end
    always @(posedge clk) begin
        if (!run) begin
            control <= 0;
            default_attr <= 0;
            scroll_x <= 0;
            scroll_y <= 0;
            map_base <= 7'h2c;
            pattern_base <= 7'h0c;
            transparent <= 15;
            text_key <= 8'he3;
            palette_index <= 0;
            palette_ctrl <= 0;
            second <= 0;
        end else if (nr_we) begin
            case (nr_addr)
                8'h14: text_key <= nr_data;
                8'h2f: scroll_x[9:8] <= nr_data[1:0];
                8'h30: scroll_x[7:0] <= nr_data;
                8'h31: scroll_y <= nr_data;
                8'h40: palette_index <= nr_data;
                8'h43: palette_ctrl <= nr_data;
                8'h4c: transparent <= nr_data[3:0];
                8'h6b: control <= nr_data;
                8'h6c: default_attr <= nr_data;
                8'h6e: map_base <= {nr_data[7],nr_data[5:0]};
                8'h6f: pattern_base <= {nr_data[7],nr_data[5:0]};
                default: ;
            endcase
            if (nr_addr == 8'h40 || nr_addr == 8'h43 || nr_addr == 8'h41)
                second <= 0;
            if (nr_addr == 8'h44) begin
                first_color <= nr_data;
                second <= !second;
            end
            if (color_write && !palette_ctrl[7])
                palette_index <= palette_index + 1'b1;
        end
    end

    // Word requests stay aligned. Bank 7 wraps at 8 KiB, bank 5 at 16 KiB.
    function [21:0] physical;
        input [6:0] base;
        input [13:0] offset;
        reg [5:0] page;
        begin
            page = base[5:0] + offset[13:8];
            physical = {5'd0,1'b1,base[6],1'b1,page[5] && !base[6],page[4:0],offset[7:0]};
        end
    endfunction

    localparam IDLE=3'd0, SETUP=3'd1, MAP=3'd2, DECODE=3'd3,
               PATTERN=3'd4, ADVANCE=3'd5;
    reg [2:0] state;
    reg bank, ready, complete, pending;
    reg [7:0] y, attr;
    reg [5:0] column, cell_id;
    reg [2:0] fine_x, display_shift;
    reg [10:0] row_base;
    reg [8:0] number;
    reg compact, text_mode, extended;
    reg display_text, display_extended;
    reg [6:0] map_page, pattern_page;
    reg half;
    wire enabled = run && control[7] && !control[6] && !pause;
    // Wrap 10-bit scroll_x (0..1023) modulo 320 in two stages (0..639 -> 0..319).
    wire [9:0] sx_mod1 = (scroll_x >= 10'd640) ? (scroll_x - 10'd640) : scroll_x;
    wire [9:0] sx_sub  = sx_mod1 - 10'd320;
    wire [8:0] sx_mod2 = (sx_mod1 >= 10'd320) ? sx_sub[8:0] : sx_mod1[8:0];
    wire       unused_sx_sub = sx_sub[9];
    wire [8:0] origin  = sx_mod2 + 9'd32;
    wire [8:0] wrapped = origin >= 9'd320 ? origin - 9'd320 : origin;
    wire [10:0] row_offset = {1'b0,y[7:3],5'b0} + {3'b0,y[7:3],3'b0};
    wire [10:0] map_word = row_base + (compact ? {6'd0,column[5:1]} : {5'd0,column});
    wire [7:0] tile_id = compact && column[0] ? data[15:8] : data[7:0];
    wire [7:0] flags = compact ? default_attr : data[15:8];
    wire [2:0] v = y[2:0] ^ {3{attr[2] && !text_mode}};
    wire [12:0] pattern_word = text_mode ? {2'b0,number,v[2:1]} : {number,v,1'b0};
    wire [7:0] char_bits = y[0] ? data[15:8] : data[7:0];
    wire returned = pending && valid;
    assign idle = state == IDLE && !req && !pending;

    // Keep accepted reads owned until their response, even on guest exit.
    // A late row is hidden. Its remaining writes cannot enter the new bank.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pending <= 0;
            req <= 0;
            state <= IDLE;
            ready <= 0;
            complete <= 0;
            bank <= 0;
            addr <= 0;
        end else begin
            if (req && accept) begin
                req <= 0;
                pending <= 1;
            end
            if (returned) pending <= 0;
            if (!enabled) begin
                req <= 0;
                state <= IDLE;
                ready <= 0;
                complete <= 0;
            end else if (line_start) begin
                bank <= ~bank;
                ready <= complete;
                complete <= 0;
                display_shift <= fine_x;
                y <= next_row + scroll_y + 8'd32;
                column <= wrapped[8:3];
                fine_x <= wrapped[2:0];
                cell_id <= 0;
                compact <= control[5];
                text_mode <= control[3];
                extended <= control[1];
                display_text <= text_mode;
                display_extended <= extended;
                map_page <= map_base;
                pattern_page <= pattern_base;
                req <= 0;
                state <= next_picture && idle ? SETUP : IDLE;
            end else begin
                case (state)
                    SETUP: begin
                        row_base <= compact ? {1'd0,row_offset[10:1]} : row_offset;
                        state <= MAP;
                    end
                    MAP: begin
                        addr <= physical(map_page,{2'b0,map_word,1'b0});
                        req <= 1;
                        state <= DECODE;
                    end
                    DECODE: if (returned) begin
                        number <= {extended && flags[0],tile_id};
                        attr <= flags;
                        state <= PATTERN;
                        half <= 0;
                    end
                    PATTERN: begin
                        addr <= physical(pattern_page,{pattern_word,1'b0});
                        req <= 1;
                        state <= ADVANCE;
                    end
                    ADVANCE: if (returned) begin
                        if (!text_mode && !half) begin
                            addr[1] <= 1;
                            req <= 1;
                            half <= 1;
                        end else if (cell_id == 32) begin
                            complete <= 1;
                            state <= IDLE;
                        end else begin
                            cell_id <= cell_id + 1'b1;
                            column <= column == 39 ? 6'd0 : column + 1'b1;
                            state <= MAP;
                        end
                    end
                    default: state <= IDLE;
                endcase
            end
        end
    end

    // Each display pixel has at least eleven fabric clocks for the RAM,
    // transform and palette lookup. Only the central picture is composited.
    (* ramstyle = "M4K, no_rw_check" *) reg [15:0] pixels [0:255];
    (* ramstyle = "M4K, no_rw_check" *) reg [7:0] attrs [0:127];
    (* ramstyle = "M4K, no_rw_check" *) reg [8:0] palette [0:511];
    wire [8:0] x = {1'b0,draw_x} + {6'd0,display_shift};
    reg [7:0] meta;
    reg [8:0] x_d;
    reg [15:0] word_q;
    reg [1:0] nibble;
    reg [2:0] bit_index;
    reg [7:0] flags_d;
    reg [8:0] palette_q, display_q;
    reg show, above, above_d, active, visible;
    wire [2:0] u = x_d[2:0] ^ {3{meta[3] && !display_text}};
    wire [7:0] pixel_byte = nibble[1] ? word_q[15:8] : word_q[7:0];
    wire [3:0] pen = nibble[0] ? pixel_byte[3:0] : pixel_byte[7:4];
    wire [7:0] lookup = display_text ? {flags_d[7:1],pixel_byte[~bit_index]} : {flags_d[7:4],pen};
    wire [8:0] pal_addr = {control[4],lookup};
    // Seed both palettes with linear RGB332->RGB333 during the boot overlay.
    reg [8:0] init_addr;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) init_addr <= 0;
        else if (!run) init_addr <= init_addr + 1'b1;
    end
    wire [8:0] palette_dest = run ? {palette_ctrl[6],palette_index} : init_addr;
    wire [8:0] palette_value = run ? color_value : {init_addr[4:2], init_addr[7:5], init_addr[1:0], init_addr[1]};
    always @(posedge clk) begin
        if (returned && state == ADVANCE && enabled) begin
            pixels[{~bank,cell_id,half}] <= text_mode ? {8'd0,char_bits} : data;
            attrs[{~bank,cell_id}] <= attr;
        end
        meta <= attrs[{bank,x[8:3]}];
        x_d <= x;
        word_q <= pixels[{bank,x_d[8:3],u[2] && !display_text}];
        nibble <= u[1:0];
        bit_index <= u;
        flags_d <= meta;
        above <= above_d;
        above_d <= control[0] || (!display_extended && !flags_d[0]);
        show <= display_text ? 1'b1 : lookup[3:0] != transparent;
        if (!run || (tile_palette && color_write))
            palette[palette_dest] <= palette_value;
        palette_q <= palette[pal_addr];
        // Register the mode and key before the shared ULA / sprite mixer.
        active <= enabled && in_picture;
        display_q <= palette_q;
        visible <= show && (!display_text || {palette_q[5:3], palette_q[8:6], palette_q[2:1]} != text_key);
    end
    // Send priority separately: the ULA key selects the final plane only.
    assign opaque = ready && active && visible;
    assign over_ula = above;
    assign rgb = {display_q[5:3], display_q[8:6], display_q[2:1]};
    assign rgb9 = display_q;
endmodule
