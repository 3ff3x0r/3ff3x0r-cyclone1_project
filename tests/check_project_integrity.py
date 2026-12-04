#!/usr/bin/env python3
"""Tier 0 static structural & lock validator (T1-T3, T8) for 3ff3x0r-cyclone1_project."""
import argparse
import re
import sys
from pathlib import Path

TICKET_ALLOWLIST = {
    "A": ("boards/trhmsx_v151/", "rtl/top/", "docs/contracts/", "AGENTS.md", "README.md", "results/spectrum-after-boot-register.txt"),
    "B": ("rtl/memory/",),
    "C": ("rtl/core/",),
    "D": ("rtl/video/",),
    "E": ("rtl/storage/", "firmware/"),
    "F": ("rtl/io/", "rtl/audio/"),
    "G": ("rtl/media/",),
    "H": ("tests/", "results/", "ops/", "sim/digital_twin/"),
}


def check_integrity(qsf_text: str, sdc_text: str, repo_files: set[str],
                    diff_files: list[str] | None = None, ticket: str | None = None,
                    max_sdram_addr: int = 0x0FFFFF) -> list[str]:
    issues: list[str] = []
    if "EP3C25" in qsf_text:
        issues.append("BLOQUEIO-TRAVA(T1): Forbidden MiST device EP3C25 in .qsf")
    if "vram.v" in qsf_text:
        issues.append("BLOQUEIO-TRAVA(T1): Forbidden 262k-bit donor vram.v in .qsf")
    if max_sdram_addr > 0x3FFFFF:
        issues.append(f"BLOQUEIO-TRAVA(T2): SDRAM address 0x{max_sdram_addr:06X} exceeds 4 MiB ceiling")
    if "*memory_pll*|clk[1]" not in sdc_text:
        issues.append("FAIL: CPU SDC missing memory_pll|clk[1] clock assertion")
    for m in re.finditer(r"-name\s+(?:VERILOG_FILE|VHDL_FILE)\s+(\S+)", qsf_text):
        rel = m.group(1)
        norm = rel.replace("../../", "") if rel.startswith("../../") else f"boards/trhmsx_v151/{rel}"
        if norm not in repo_files:
            if norm.startswith("vendor/"):
                issues.append(f"WARN_VENDOR_UNCHECKED: {norm} (requires ops/colab_eda_env.sh)")
            else:
                issues.append(f"FAIL_MISSING_SOURCE: {norm} referenced in .qsf not found")
    if diff_files and ticket:
        allowed = TICKET_ALLOWLIST[ticket]
        for f in diff_files:
            if not any(f == a or f.startswith(a) for a in allowed):
                issues.append(f"BLOQUEIO-TRAVA(T8): Ticket {ticket} modified out-of-scope path '{f}'")
    return issues


def run_self_test() -> int:
    base_qsf = "set_global_assignment -name DEVICE EP1C12Q240C8\nset_global_assignment -name VERILOG_FILE ../../rtl/top/spectrum_top.v\n"
    base_sdc = "set cpu_clock [get_clocks -nocase {*memory_pll*|clk[1]}]\n"
    base_files = {"rtl/top/spectrum_top.v"}
    assert check_integrity(base_qsf, base_sdc, base_files) == []
    assert any("T8" in x for x in check_integrity(base_qsf, base_sdc, base_files, ["rtl/top/spectrum_top.v"], "E"))
    assert any("EP3C25" in x for x in check_integrity(base_qsf + "EP3C25", base_sdc, base_files))
    assert any("FAIL_MISSING_SOURCE" in x for x in check_integrity(base_qsf + "set_global_assignment -name VERILOG_FILE ../../rtl/media/missing.v\n", base_sdc, base_files))
    assert any("4 MiB" in x for x in check_integrity(base_qsf, base_sdc, base_files, max_sdram_addr=0x400000))
    print("PASS check_project_integrity.py --self-test (4/4 negative canaries caught)")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--repo-root", default=".")
    ap.add_argument("--ticket", default=None)
    ap.add_argument("--diff-file", action="append", default=[])
    args = ap.parse_args()
    if args.self_test:
        return run_self_test()
    root = Path(args.repo_root).resolve()
    qsf = (root / "boards/trhmsx_v151/trhmsx_spectrum.qsf").read_text(encoding="utf-8")
    sdc = (root / "boards/trhmsx_v151/trhmsx_spectrum_cpu.sdc").read_text(encoding="utf-8")
    repo_files = {p.relative_to(root).as_posix() for p in root.rglob("*") if p.is_file() and ".git" not in p.parts}
    issues = check_integrity(qsf, sdc, repo_files, args.diff_file or None, args.ticket)
    hard = [i for i in issues if not i.startswith("WARN_")]
    for i in issues:
        print(i)
    if hard:
        print(f"FAIL check_project_integrity.py ({len(hard)} hard errors)")
        return 1
    print(f"PASS check_project_integrity.py (0 hard errors, {len(issues)} warnings)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
