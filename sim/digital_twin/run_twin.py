#!/usr/bin/env python3
"""Build & run the C++20 Verilator Physical Digital Twin across parallel corners and canaries."""
import concurrent.futures
import json
import os
import re
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
BUILD_DIR = Path("/tmp/twin_build")

RTL_FILES = [
    "rtl/top/spectrum_top.v", "rtl/top/boot_orchestrator.v", "rtl/top/boot_bus_adapter.v",
    "rtl/memory/mem_subsystem.v", "rtl/memory/mem_arbiter.v", "rtl/memory/sdram_x16.v", "rtl/memory/screen_mirror.v",
    "rtl/core/core_subsystem.v", "rtl/core/cpu_clock_bridge.v", "rtl/core/spectrum_mmu.v",
    "rtl/core/spectrum_io.v", "rtl/core/spectrum_ula.v",
    "rtl/video/video_subsystem.v", "rtl/video/video_clock_enables.v", "rtl/video/video_scandoubler.v",
    "rtl/io/input_subsystem.v", "rtl/io/ps2_receiver.v", "rtl/io/spectrum_ps2_keyboard.v",
    "rtl/audio/audio_subsystem.v", "rtl/audio/ay_3_8912.v",
    "rtl/storage/boot_sd_bridge.v", "rtl/storage/sd_spi_reader.v", "rtl/media/tap_player.v",
]


def sanitize_ghdl_verilog(src: Path, dst: Path) -> None:
    text = src.read_text(encoding="utf-8")
    text = re.sub(r"([A-Za-z0-9_]+)\\([A-Za-z0-9_]+)\s", r"\1_\2_v ", text)
    text = re.sub(r"\bdo\b", "do_v", text)
    out, seen = [], set()
    for line in text.splitlines(keepends=True):
        if re.match(r"^\s*module\b", line):
            seen = set()
        m = re.match(r"^\s*wire\s+(?:\[[^\]]+\]\s+)?([A-Za-z0-9_]+)\s*;\s*$", line)
        if m:
            if m.group(1) in seen:
                continue
            seen.add(m.group(1))
        out.append(line)
    dst.write_text("".join(out), encoding="utf-8")


def build_twin() -> Path:
    BUILD_DIR.mkdir(parents=True, exist_ok=True)
    t80 = " ".join(f"vendor/ZX_Spectrum-128K_MIST/T80/{f}" for f in ["T80_Pack.vhd", "T80_ALU.vhd", "T80_MCode.vhd", "T80_Reg.vhd"])
    raw_net = BUILD_DIR / "cpu_netlist.v"
    clean_net = BUILD_DIR / "cpu_netlist_clean.v"
    subprocess.run(
        f"ghdl -a --std=93 -fsynopsys -fexplicit --syn-binding --workdir={BUILD_DIR} -Werror -Wno-hide "
        f"{t80} rtl/core/T80.vhd rtl/core/T80pa.vhd && "
        f"ghdl -a --std=93 --workdir={BUILD_DIR} -Werror rtl/core/spectrum_cpu.vhd && "
        f"ghdl synth --std=93 -fsynopsys -fexplicit --syn-binding -Werror --workdir={BUILD_DIR} --latches "
        f"--out=verilog spectrum_cpu > {raw_net}",
        shell=True, cwd=REPO_ROOT, check=True,
    )
    sanitize_ghdl_verilog(raw_net, clean_net)
    jobs = os.cpu_count() or 2
    subprocess.run(
        f"verilator --cc --exe --build -j {jobs} --threads 1 --savable -O3 --x-assign fast --x-initial unique "
        f"-Wno-BLKSEQ -Wno-UNOPTFLAT -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-CASEINCOMPLETE -Wno-UNSIGNED "
        f"-Wno-PINMISSING -Wno-UNUSED -Wno-LATCH -Wno-COMBDLY -Wno-MULTIDRIVEN "
        f"--top-module spectrum_top -Mdir {BUILD_DIR}/obj_dir "
        f"-CFLAGS '-std=c++20 -O2 -march=native -DNDEBUG' "
        f"{' '.join(RTL_FILES)} {clean_net} {REPO_ROOT}/sim/digital_twin/tb_trhmsx_twin.cpp",
        shell=True, cwd=REPO_ROOT, check=True,
    )
    return BUILD_DIR / "obj_dir" / "Vspectrum_top"


def run_one(args: tuple[Path, str]) -> dict:
    bin_path, flags = args
    out = subprocess.check_output(f"{bin_path} {flags}", shell=True, text=True).strip()
    return json.loads(out)


def main() -> int:
    bin_path = build_twin()
    tasks = [
        (bin_path, "--cycles=1000000 --corner=nominal"),
        (bin_path, "--cycles=250000 --corner=sdram_skew"),
        (bin_path, "--cycles=250000 --corner=hostile_io"),
        (bin_path, "--cycles=100000 --canary=refresh"),
        (bin_path, "--cycles=100000 --canary=skew"),
        (bin_path, "--cycles=100000 --canary=dq_clash"),
    ]
    with concurrent.futures.ThreadPoolExecutor(max_workers=os.cpu_count() or 2) as ex:
        results = list(ex.map(run_one, tasks))
    print(json.dumps(results, indent=2))
    # Verify nominal & corners pass with 0 violations and all 3 injected hardware canaries fire
    for r in results[:3]:
        assert r["mem_ready"] == 1 and r["clocks_ready"] == 1 and r["cpu_mem_deadline_miss"] == 0
        assert r["refresh_violations"] == 0 and r["timing_violations"] == 0 and r["dq_clashes"] == 0
    assert results[3]["refresh_violations"] > 0, "Missed refresh canary"
    assert results[4]["timing_violations"] > 0, "Missed skew canary"
    assert results[5]["dq_clashes"] > 0, "Missed DQ clash canary"
    print("PASS run_twin.py: all corners clean and all hardware canaries detected")
    return 0


if __name__ == "__main__":
    sys.exit(main())
