module audio_subsystem (
    input  wire       clk_sys,
    input  wire       rst_n,
    input  wire       guest_reset_n,
    input  wire       cfg_psg_enable,
    input  wire       cfg_turbosound_en,
    input  wire       cfg_dac_en,
    input  wire       cfg_ay_acb,
    input  wire [2:0] cfg_volume,
    input  wire       ce_psg,
    input  wire       ay_req,
    input  wire [1:0] ay_op,
    input  wire [7:0] ay_wdata,
    output reg  [7:0] ay_rdata,
    input  wire       dac_we,
    input  wire [7:0] dac_wdata,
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
    // TurboSound (NedoPC / ZX Spectrum Next): FFFDh write with bits [7:1]==7'b1111111
    // selects AY chip 0 (bit 0 == 1, FFh) or AY chip 1 (bit 0 == 0, FEh).
    reg ay_chip_sel;
    wire ts_chip_cmd = cfg_turbosound_en && ay_req && (ay_op == 2'd0) && (ay_wdata[7:1] == 7'b1111111);
    wire ay0_req = ay_req && !ts_chip_cmd && !ay_chip_sel;
    wire ay1_req = ay_req && !ts_chip_cmd &&  ay_chip_sel && cfg_turbosound_en;

    wire [7:0] ay0_rdata, ay1_rdata;
    wire [7:0] psg_a, psg_b, psg_c;
    wire [7:0] psg1_a, psg1_b, psg1_c;
    wire [3:0] ay1_dbg_sel_unused;
    wire unused_ay1_dbg = &{1'b0, ay1_dbg_sel_unused};
    reg        ce_psg_r;

    ay_3_8912 psg (
        .clk_sys(clk_sys), .rst_n(rst_n), .guest_reset_n(guest_reset_n),
        .cfg_psg_enable(cfg_psg_enable),
        .ce_psg(ce_psg_r), .ay_req(ay0_req), .ay_op(ay_op), .ay_wdata(ay_wdata),
        .ay_rdata(ay0_rdata), .psg_a(psg_a), .psg_b(psg_b), .psg_c(psg_c),
        .ay_dbg_sel(ay_dbg_sel)
    );

    ay_3_8912 psg1 (
        .clk_sys(clk_sys), .rst_n(rst_n), .guest_reset_n(guest_reset_n),
        .cfg_psg_enable(cfg_psg_enable && cfg_turbosound_en),
        .ce_psg(ce_psg_r), .ay_req(ay1_req), .ay_op(ay_op), .ay_wdata(ay_wdata),
        .ay_rdata(ay1_rdata), .psg_a(psg1_a), .psg_b(psg1_b), .psg_c(psg1_c),
        .ay_dbg_sel(ay1_dbg_sel_unused)
    );

    wire [7:0] ay_rdata_mux = (ay_chip_sel && cfg_turbosound_en) ? ay1_rdata : ay0_rdata;
    assign ear_bit = tap_ear_valid ? tap_ear_bit : ear_idle_bit;
    assign mic_out = rst_n && guest_reset_n && mic_bit;

    // SpecDrum (DFh) / Covox (FBh) 8-bit DAC sample register.
    // Remains 0 until first guest write so non-DAC games have zero DC offset.
    reg       dac_active;
    reg [7:0] dac_sample;

    // Stereo AY mixing (ABC default, ACB when cfg_ay_acb=1) across both AY chips.
    wire [7:0] psg0_mid = cfg_ay_acb ? psg_c : psg_b;
    wire [7:0] psg0_rgt = cfg_ay_acb ? psg_b : psg_c;
    wire [7:0] psg1_mid = cfg_ay_acb ? psg1_c : psg1_b;
    wire [7:0] psg1_rgt = cfg_ay_acb ? psg1_b : psg1_c;

    wire [8:0] ay0_l = {1'b0, psg_a}    + {1'b0, psg0_mid};
    wire [8:0] ay0_r = {1'b0, psg0_rgt} + {1'b0, psg0_mid};
    wire [8:0] ay1_l = {1'b0, psg1_a}   + {1'b0, psg1_mid};
    wire [8:0] ay1_r = {1'b0, psg1_rgt} + {1'b0, psg1_mid};
    wire [9:0] ay_sum_l = {1'b0, ay0_l} + {1'b0, ay1_l};
    wire [9:0] ay_sum_r = {1'b0, ay0_r} + {1'b0, ay1_r};
    // Pipeline the dual-AY stereo sum before mixing with beeper/tape/DAC
    // so the 85.9 MHz audio path stays well inside a single clock period.
    reg [5:0] ay_mix_l_r, ay_mix_r_r;
    reg       beeper_bit_r, tape_mon_r;
    wire unused_ay_lsb = &{ay_sum_l[3:0], ay_sum_r[3:0], dac_sample[3:0], ay_mix_l_r[0], ay_mix_r_r[0]};

    wire [4:0] dac_contrib = (dac_active && cfg_dac_en) ? {1'b0, dac_sample[7:4]} : 5'd0;
    wire [7:0] mix_l = {3'b000, ay_mix_l_r[5:1]} +
                       (beeper_bit_r ? 8'd16 : 8'd0) +
                       (tape_mon_r   ? 8'd16 : 8'd0) +
                       {3'd0, dac_contrib};
    wire [7:0] mix_r = {3'b000, ay_mix_r_r[5:1]} +
                       (beeper_bit_r ? 8'd16 : 8'd0) +
                       (tape_mon_r   ? 8'd16 : 8'd0) +
                       {3'd0, dac_contrib};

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
            ce_psg_r    <= 1'b0;
            ay_chip_sel <= 1'b0;
            ay_rdata    <= 8'hff;
            dac_active  <= 1'b0;
            dac_sample  <= 8'd0;
            ay_mix_l_r   <= 6'd0;
            ay_mix_r_r   <= 6'd0;
            beeper_bit_r <= 1'b0;
            tape_mon_r   <= 1'b0;
            sat_l_r      <= 6'd0;
            sat_r_r      <= 6'd0;
            audio_l      <= 6'd0;
            audio_r      <= 6'd0;
        end else if (!guest_reset_n) begin
            ce_psg_r     <= 1'b0;
            ay_chip_sel  <= 1'b0;
            ay_rdata     <= 8'hff;
            dac_active   <= 1'b0;
            dac_sample   <= 8'd0;
            ay_mix_l_r   <= 6'd0;
            ay_mix_r_r   <= 6'd0;
            beeper_bit_r <= 1'b0;
            tape_mon_r   <= 1'b0;
            sat_l_r      <= 6'd0;
            sat_r_r      <= 6'd0;
            audio_l      <= 6'd0;
            audio_r      <= 6'd0;
        end else begin
            ce_psg_r <= ce_psg;
            ay_rdata <= ay_rdata_mux;
            if (ts_chip_cmd)
                ay_chip_sel <= !ay_wdata[0] && cfg_turbosound_en;
            if (dac_we && cfg_dac_en) begin
                dac_active <= 1'b1;
                dac_sample <= dac_wdata;
            end
            ay_mix_l_r   <= ay_sum_l[9:4];
            ay_mix_r_r   <= ay_sum_r[9:4];
            beeper_bit_r <= beeper_bit;
            tape_mon_r   <= tap_ear_valid && tap_ear_bit;
            sat_l_r <= (|mix_l[7:6]) ? 6'd63 : mix_l[5:0];
            sat_r_r <= (|mix_r[7:6]) ? 6'd63 : mix_r[5:0];
            audio_l <= mic_record ? {6{mic_bit}} : scale_vol(sat_l_r, cfg_volume);
            audio_r <= scale_vol(sat_r_r, cfg_volume);
        end
    end
endmodule
