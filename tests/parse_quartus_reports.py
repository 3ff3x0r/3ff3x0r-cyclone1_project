#!/usr/bin/env python3
"""Quartus II 11.0 SP1 report parser & sim/digital_twin/calibration.json generator."""
import argparse
import json
import re
import sys
from pathlib import Path

LE_LIMIT = 12060
M4K_LIMIT = 52
PLL_LIMIT = 2


def parse_quartus_summary(text: str) -> dict:
    le_m = re.search(r"Total logic elements\s*:\s*([\d,]+)\s*/\s*12,060", text)
    m4k_m = re.search(r"Total M4K blocks\s*:\s*(\d+)\s*/\s*52", text)
    pll_m = re.search(r"Total PLLs\s*:\s*(\d+)\s*/\s*2", text)
    slacks = [float(s) for s in re.findall(r"Worst-case Setup Slack[^:]*:\s*([+-]?\d+\.\d+)\s*ns", text)]
    if not (le_m and m4k_m and pll_m and slacks):
        raise ValueError("Missing required Quartus II 11.0 SP1 summary fields")
    le = int(le_m.group(1).replace(",", ""))
    m4k = int(m4k_m.group(1))
    pll = int(pll_m.group(1))
    free_le_pct = round((LE_LIMIT - le) / LE_LIMIT * 100.0, 1)
    min_slack_ns = min(slacks)
    fit_ok = (le <= LE_LIMIT) and (m4k <= M4K_LIMIT) and (pll <= PLL_LIMIT) and (min_slack_ns >= 0.0)
    return {
        "le": le,
        "le_limit": LE_LIMIT,
        "free_le_pct": free_le_pct,
        "m4k": m4k,
        "m4k_limit": M4K_LIMIT,
        "pll": pll,
        "pll_limit": PLL_LIMIT,
        "min_slack_ns": min_slack_ns,
        "fit_ok": fit_ok,
        "planning_margin_10pct_ok": free_le_pct >= 10.0,
    }


def build_calibration(source_sha: str, parsed: dict | None = None) -> dict:
    return {
        "schema_version": 1,
        "source_sha": source_sha,
        "source_type": "quartus_sta" if parsed else "datasheet_default",
        "clk_sys_mhz": 85.909,
        "e0_phase_lead_ps": -2909,
        "sdram_setup_slack_ps": int(round(parsed["min_slack_ns"] * 1000)) if parsed else None,
        "sdram_hold_slack_ps": None,
        "cpu_clock_slack_ps": None,
    }


def run_self_test() -> int:
    ok_sample = (
        "Total logic elements : 7,842 / 12,060 ( 65 % )\n"
        "Total M4K blocks : 36 / 52 ( 69 % )\n"
        "Total PLLs : 1 / 2 ( 50 % )\n"
        "Worst-case Setup Slack (clk_sys 85.909 MHz) : +0.842 ns\n"
    )
    bad_sample = (
        "Total logic elements : 11,210 / 12,060 ( 93 % )\n"
        "Total M4K blocks : 53 / 52 ( 102 % )\n"
        "Total PLLs : 1 / 2 ( 50 % )\n"
        "Worst-case Setup Slack (clk_sys 85.909 MHz) : -0.410 ns\n"
    )
    p_ok = parse_quartus_summary(ok_sample)
    p_bad = parse_quartus_summary(bad_sample)
    assert p_ok["fit_ok"] and p_ok["planning_margin_10pct_ok"]
    assert not p_bad["fit_ok"] and not p_bad["planning_margin_10pct_ok"]
    cal = build_calibration("13a91c81", p_ok)
    assert cal["schema_version"] == 1 and cal["sdram_setup_slack_ps"] == 842
    print("PASS parse_quartus_reports.py --self-test")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--input", help="Path to Quartus .fit/.sta summary file")
    ap.add_argument("--sha", default="unknown")
    args = ap.parse_args()
    if args.self_test:
        return run_self_test()
    if not args.input:
        ap.error("--input is required unless --self-test is set")
    parsed = parse_quartus_summary(Path(args.input).read_text(encoding="utf-8"))
    print(json.dumps({"metrics": parsed, "calibration": build_calibration(args.sha, parsed)}, indent=2))
    return 0 if parsed["fit_ok"] else 2


if __name__ == "__main__":
    sys.exit(main())
