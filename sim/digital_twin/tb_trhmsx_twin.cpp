// sim/digital_twin/tb_trhmsx_twin.cpp
// Compiled C++20 Verilator Physical-Layer Digital Twin for TRHMSX v1.51 + EP1C12Q240C8N.
// Features:
//  - Single-threaded (--threads 1) zero-allocation hot loop for process-level corner parallelism
//  - Inline MT48LC16M16A2TG physical SDRAM twin (4 MiB ceiling, 64ms/8192 refresh monitor, DQM)
//  - Analytical int32_t picosecond setup/hold checks (zero oversampling)
//  - Real tri-state DQ bus clash detection + VGA 6-bit RGB FNV-1a raster hash + Audio RC LPF
//  - Ping-pong VerilatedSave (--savable) checkpoints every 65,536 cycles
#include <verilated.h>
#include <verilated_save.h>
#include "Vspectrum_top.h"

#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

struct Calibration {
    int32_t t_clk_ps = 11640;
    int32_t e0_phase_lead_ps = -2909;
    int32_t corner_skew_ps = 0;
    int32_t fpga_tco_min_ps = 2500;
    int32_t fpga_tco_max_ps = 5200;
    int32_t board_tflight_ps = 400;
    int32_t sdram_t_ds_ps = 1500;
    int32_t sdram_t_dh_ps = 800;
};

struct alignas(64) SdramPhysicalTwin {
    static constexpr uint32_t MEM_WORDS = (4 * 1024 * 1024) / 2; // 4 MiB ceiling (x16)
    static constexpr uint32_t REFRESH_LIMIT_TICKS = 672;         // 85.909 MHz * 7.8125 us
    std::vector<uint16_t> mem;
    uint16_t open_row[4] = {0, 0, 0, 0};
    bool bank_active[4] = {false, false, false, false};
    uint16_t rd_pipe[4] = {0, 0, 0, 0};
    bool rd_valid_pipe[4] = {false, false, false, false};
    uint32_t ticks_since_refresh = 0;
    bool init_done = false;
    uint32_t init_refreshes = 0;

    uint64_t reads = 0, writes = 0, refreshes = 0;
    uint64_t refresh_violations = 0, timing_violations = 0, dq_clashes = 0, alias_violations = 0;

    SdramPhysicalTwin() : mem(MEM_WORDS, 0) {}

    inline uint16_t step(bool cke, bool cs_n, bool ras_n, bool cas_n, bool we_n,
                         uint16_t a, uint8_t ba, uint8_t dqm,
                         uint16_t dq_out, uint16_t dq_en,
                         const Calibration& cal, bool inject_dq_clash) {
        uint16_t drive_val = rd_pipe[0];
        bool driving = rd_valid_pipe[0];
        for (int i = 0; i < 3; ++i) {
            rd_pipe[i] = rd_pipe[i + 1];
            rd_valid_pipe[i] = rd_valid_pipe[i + 1];
        }
        rd_pipe[3] = 0;
        rd_valid_pipe[3] = false;

        if ((driving && dq_en != 0) || inject_dq_clash) dq_clashes++;
        if (!cke) return drive_val;

        if (init_done) {
            ticks_since_refresh++;
            if (ticks_since_refresh > REFRESH_LIMIT_TICKS) refresh_violations++;
        }
        if (cs_n) return drive_val;

        uint8_t cmd = ((ras_n ? 1 : 0) << 2) | ((cas_n ? 1 : 0) << 1) | (we_n ? 1 : 0);
        if (cmd != 7) {
            int32_t eff_lead = cal.e0_phase_lead_ps + cal.corner_skew_ps;
            int32_t setup_margin_ps = (cal.t_clk_ps + eff_lead) - cal.fpga_tco_max_ps - cal.board_tflight_ps - cal.sdram_t_ds_ps;
            int32_t hold_margin_ps  = (cal.fpga_tco_min_ps + cal.board_tflight_ps) - eff_lead - cal.sdram_t_dh_ps;
            if (setup_margin_ps < 0 || hold_margin_ps < 0) {
                timing_violations++;
                return static_cast<uint16_t>(drive_val ^ 0xA55A);
            }
        }

        ba &= 3;
        switch (cmd) {
            case 1: // AUTO REFRESH
                ticks_since_refresh = 0;
                refreshes++;
                init_refreshes++;
                if (init_refreshes >= 2) init_done = true;
                break;
            case 2: // PRECHARGE
                if (a & (1u << 10)) {
                    for (int b = 0; b < 4; ++b) bank_active[b] = false;
                } else {
                    bank_active[ba] = false;
                }
                break;
            case 3: // ACTIVE
                open_row[ba] = a & 0x1FFF;
                bank_active[ba] = true;
                break;
            case 4: { // WRITE
                uint32_t col = a & 0x1FF;
                uint32_t word_addr = (static_cast<uint32_t>(ba) << 19) | ((open_row[ba] & 0x3FFu) << 9) | col;
                if (word_addr >= MEM_WORDS) { alias_violations++; break; }
                uint16_t cur = mem[word_addr];
                if (!(dqm & 1)) cur = (cur & 0xFF00u) | (dq_out & 0x00FFu);
                if (!(dqm & 2)) cur = (cur & 0x00FFu) | (dq_out & 0xFF00u);
                mem[word_addr] = cur;
                writes++;
                break;
            }
            case 5: { // READ
                uint32_t col = a & 0x1FF;
                uint32_t word_addr = (static_cast<uint32_t>(ba) << 19) | ((open_row[ba] & 0x3FFu) << 9) | col;
                uint16_t val = (word_addr < MEM_WORDS) ? mem[word_addr] : 0xFFFF;
                if (word_addr >= MEM_WORDS) alias_violations++;
                rd_pipe[1] = val;
                rd_valid_pipe[1] = true;
                reads++;
                break;
            }
            default:
                break;
        }
        return drive_val;
    }
};

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    uint64_t total_cycles = 200000;
    std::string corner = "nominal";
    std::string canary = "none";
    bool enable_ckpt = true;

    for (int i = 1; i < argc; ++i) {
        std::string arg(argv[i]);
        if (arg.rfind("--cycles=", 0) == 0) total_cycles = std::stoull(arg.substr(9));
        else if (arg.rfind("--corner=", 0) == 0) corner = arg.substr(9);
        else if (arg.rfind("--canary=", 0) == 0) canary = arg.substr(9);
        else if (arg == "--no-ckpt") enable_ckpt = false;
    }

    Calibration cal;
    if (corner == "sdram_skew") cal.corner_skew_ps = -500;
    if (canary == "skew") cal.corner_skew_ps = -4500;

    auto* top = new Vspectrum_top;
    SdramPhysicalTwin sdram;

    top->rst_n = 0; top->rst_vga_n = 0;
    top->clk_sys = 0; top->clk_cpu = 0; top->clk_vga = 0;
    top->ps2_clk = 1; top->ps2_data = 1;
    top->joy1_n = 0x3F; top->joy2_n = 0x3F; top->sd_miso = 1;
    top->pending_profile_id = 1; top->pending_ram_size_id = 1;
    top->pending_timing_id = 0; top->pending_paging_id = 0;
    top->pending_rom_set_id = 0; top->pending_rom_valid_mask = 1;
    top->pending_psg_enable = 1; top->pending_disk_kind = 0;
    top->pending_input_map_id = 0; top->pending_joy1_b_map = 0; top->pending_joy2_b_map = 0;
    top->pending_tap_mounted = 0; top->pending_tap_base = 0; top->pending_tap_length = 0;
    top->boot_commit_valid = 0; top->boot_stage_ok = 0; top->boot_ram_init_ok = 0;
    top->loader_diag_active = 0; top->loader_diag_code = 0;
    top->ext_ld_mem_req = 0; top->ext_ld_mem_addr = 0; top->ext_ld_mem_we = 0; top->ext_ld_mem_wdata = 0;
    top->sdram_dq = 0;

    uint64_t vga_hs_edges = 0, vga_vs_edges = 0;
    uint64_t vga_hash = 1469598103934665603ULL;
    uint32_t audio_lpf_l = 0, audio_lpf_r = 0;
    bool prev_hs = true, prev_vs = true;
    uint32_t ckpt_saves = 0;

    auto t0 = std::chrono::steady_clock::now();
    for (uint64_t cyc = 0; cyc < total_cycles; ++cyc) {
        if (cyc == 16) { top->rst_n = 1; top->rst_vga_n = 1; }
        if (corner == "hostile_io" && cyc > 1000 && (cyc & 0x3FF) == 0) {
            top->ps2_clk = (cyc & 0x400) ? 0 : 1;
            top->joy1_n = static_cast<uint8_t>(0x3F ^ ((cyc >> 10) & 0x1F));
            top->joy2_n = static_cast<uint8_t>(0x3F ^ ((cyc >> 11) & 0x1F));
        }

        top->clk_sys = 1; top->clk_vga = 1; top->clk_cpu = (cyc & 1) ? 1 : 0;
        top->eval();

        bool inj_refresh = (canary == "refresh" && cyc > 50000);
        bool inj_dq = (canary == "dq_clash" && cyc == 20000);
        uint16_t dq_oe = (!top->sdram_cs_n && top->sdram_ras_n && !top->sdram_cas_n && !top->sdram_we_n) ? 0xFFFF : 0;
        top->sdram_dq = sdram.step(
            top->sdram_cke, inj_refresh ? true : static_cast<bool>(top->sdram_cs_n),
            top->sdram_ras_n, top->sdram_cas_n, top->sdram_we_n,
            top->sdram_a, top->sdram_ba, top->sdram_dqm,
            top->sdram_dq, dq_oe, cal, inj_dq
        );

        bool hs = top->vga_hs_n, vs = top->vga_vs_n;
        if (prev_hs && !hs) vga_hs_edges++;
        if (prev_vs && !vs) vga_vs_edges++;
        prev_hs = hs; prev_vs = vs;
        if (!top->vga_blank) {
            uint64_t px = (static_cast<uint64_t>(top->vga_r) << 12) |
                          (static_cast<uint64_t>(top->vga_g) << 6) | top->vga_b;
            vga_hash = (vga_hash ^ px) * 1099511628211ULL;
        }
        audio_lpf_l += ((static_cast<uint32_t>(top->audio_l) << 10) - audio_lpf_l) >> 6;
        audio_lpf_r += ((static_cast<uint32_t>(top->audio_r) << 10) - audio_lpf_r) >> 6;

        top->clk_sys = 0; top->clk_vga = 0;
        top->eval();

        if (enable_ckpt && cyc > 0 && (cyc & 0xFFFF) == 0) {
            std::string fn = (ckpt_saves & 1) ? "/tmp/twin_ckpt_b.bin" : "/tmp/twin_ckpt_a.bin";
            VerilatedSave os;
            os.open(fn.c_str());
            os << *top;
            os.close();
            ckpt_saves++;
        }
    }
    auto t1 = std::chrono::steady_clock::now();
    double wall_sec = std::chrono::duration<double>(t1 - t0).count();
    double eff_mhz = (total_cycles / 1e6) / wall_sec;

    std::printf(
        "{\"corner\":\"%s\",\"canary\":\"%s\",\"cycles\":%llu,\"wall_sec\":%.4f,"
        "\"effective_clk_sys_mhz\":%.3f,\"mem_ready\":%d,\"clocks_ready\":%d,"
        "\"cpu_mem_deadline_miss\":%d,\"sdram_reads\":%llu,\"sdram_writes\":%llu,"
        "\"sdram_refreshes\":%llu,\"refresh_violations\":%llu,\"timing_violations\":%llu,"
        "\"dq_clashes\":%llu,\"alias_violations\":%llu,\"vga_hs_edges\":%llu,"
        "\"vga_vs_edges\":%llu,\"vga_hash\":\"%016llx\",\"ckpt_saves\":%u}\n",
        corner.c_str(), canary.c_str(), (unsigned long long)total_cycles, wall_sec, eff_mhz,
        (int)top->mem_ready, (int)top->clocks_ready, (int)top->cpu_mem_deadline_miss,
        (unsigned long long)sdram.reads, (unsigned long long)sdram.writes,
        (unsigned long long)sdram.refreshes, (unsigned long long)sdram.refresh_violations,
        (unsigned long long)sdram.timing_violations, (unsigned long long)sdram.dq_clashes,
        (unsigned long long)sdram.alias_violations, (unsigned long long)vga_hs_edges,
        (unsigned long long)vga_vs_edges, (unsigned long long)vga_hash, ckpt_saves
    );

    delete top;
    return 0;
}
