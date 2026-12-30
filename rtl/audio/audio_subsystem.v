module audio_subsystem (
    input  wire       clk_sys,
    input  wire       rst_n,
    input  wire       guest_reset_n,
    input  wire       cfg_psg_enable,
    input  wire       cfg_tape_sound,
    input  wire [2:0] cfg_volume,
    input  wire       ce_psg,
    input  wire       ay_req,
    input  wire [1:0] ay_op,
    input  wire [7:0] ay_wdata,
    output wire [7:0] ay_rdata,
    input  wire       beeper_bit,
    input  wire       mic_bit,
    input  wire       mic_record,
    output wire       mic_out,
    input  wire       ear_idle_bit,
    input  wire       tap_ear_valid,
    input  wire       tap_ear_bit,
    output wire       ear_bit,
    output reg  [5:0] audio_l,
    output reg  [5:0] audio_r,
    output wire [3:0] ay_dbg_sel
);
    wire [7:0] psg_a, psg_b, psg_c;
    ay_3_8912 psg (
        .clk_sys(clk_sys), .rst_n(rst_n), .guest_reset_n(guest_reset_n),
        .cfg_psg_enable(cfg_psg_enable),
        .ce_psg(ce_psg), .ay_req(ay_req), .ay_op(ay_op), .ay_wdata(ay_wdata),
        .ay_rdata(ay_rdata), .psg_a(psg_a), .psg_b(psg_b), .psg_c(psg_c),
        .ay_dbg_sel(ay_dbg_sel)
    );

    assign ear_bit = tap_ear_valid ? tap_ear_bit : ear_idle_bit;
    assign mic_out = rst_n && guest_reset_n && mic_bit;

    // A/B left, C/B right. Each PSG pair sums to at most 510, giving
    // at most 31 after scaling. The beeper adds 32 for a maximum of 63.
    wire [8:0] ay_l = {1'b0, psg_a} + {1'b0, psg_b};
    wire [8:0] ay_r = {1'b0, psg_c} + {1'b0, psg_b};
    wire unused_ay_lsb = &{ay_l[3:0], ay_r[3:0]};
    wire tape_mon = cfg_tape_sound && tap_ear_valid && tap_ear_bit;
    wire [6:0] mix_l = {1'b0, beeper_bit, ay_l[8:4]} + (tape_mon ? 7'd16 : 7'd0);
    wire [6:0] mix_r = {1'b0, beeper_bit, ay_r[8:4]} + (tape_mon ? 7'd16 : 7'd0);

    function [5:0] scale_vol;
        input [5:0] sample;
        input [2:0] level;
        begin
            case (level)
                3'd0:    scale_vol = 6'd0;                                         // Mute
                3'd1:    scale_vol = {3'd0, sample[5:3]};                          // 12%
                3'd2:    scale_vol = {2'd0, sample[5:2]};                          // 25%
                3'd3:    scale_vol = {1'd0, sample[5:1]};                          // 50%
                3'd4:    scale_vol = {1'd0, sample[5:1]} + {2'd0, sample[5:2]};    // 75%
                default: scale_vol = sample;                                       // 100%
            endcase
        end
    endfunction

    reg [5:0] sat_l_r, sat_r_r;
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            sat_l_r <= 6'd0;
            sat_r_r <= 6'd0;
            audio_l <= 6'd0;
            audio_r <= 6'd0;
        end else if (!guest_reset_n) begin
            sat_l_r <= 6'd0;
            sat_r_r <= 6'd0;
            audio_l <= 6'd0;
            audio_r <= 6'd0;
        end else begin
            sat_l_r <= mix_l[6] ? 6'd63 : mix_l[5:0];
            sat_r_r <= mix_r[6] ? 6'd63 : mix_r[5:0];
            audio_l <= mic_record ? {6{mic_bit}} : scale_vol(sat_l_r, cfg_volume);
            audio_r <= scale_vol(sat_r_r, cfg_volume);
        end
    end
endmodule
