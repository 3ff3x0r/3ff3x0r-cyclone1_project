#!/usr/bin/env bash
# tests/run_all_checks.sh — Unified fail-closed regression runner across all 9 TB suites
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$(mktemp -d /tmp/cyclone1-all-checks.XXXXXX)"
trap 'rm -rf "${BUILD_DIR}"' EXIT
cd "${REPO_ROOT}"

TIMEOUT_SEC="${CHECK_TIMEOUT_SEC:-60}"
PASS_COUNT=0
FAIL_COUNT=0

run_suite() {
  local name="$1"
  shift
  echo "=== [RUN] ${name} ==="
  local log="${BUILD_DIR}/$(echo "${name}" | tr '/ ' '__').log"
  if timeout "${TIMEOUT_SEC}" "$@" >"${log}" 2>&1; then
    if grep -q "FAIL" "${log}"; then
      echo "FAIL ${name} (FAIL token detected in output)"
      tail -n 10 "${log}"
      FAIL_COUNT=$((FAIL_COUNT + 1))
    else
      echo "PASS ${name}"
      grep -E "PASS" "${log}" | tail -n 3 || true
      PASS_COUNT=$((PASS_COUNT + 1))
    fi
  else
    echo "FAIL ${name} (non-zero exit or timeout >${TIMEOUT_SEC}s)"
    tail -n 12 "${log}"
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}

run_suite "tier0/check_project_integrity" python3 tests/check_project_integrity.py --self-test
run_suite "tier0/parse_quartus_reports" python3 tests/parse_quartus_reports.py --self-test
run_suite "rtl/io/tb/run_checks.sh" bash rtl/io/tb/run_checks.sh
run_suite "rtl/memory/tb/mem_subsystem_tb" bash -c "iverilog -g2012 -o '${BUILD_DIR}/mem.vvp' rtl/memory/mem_subsystem.v rtl/memory/mem_arbiter.v rtl/memory/sdram_x16.v rtl/memory/screen_mirror.v rtl/memory/tb/sdram_x16_model.v rtl/memory/tb/mem_subsystem_tb.v && vvp -N '${BUILD_DIR}/mem.vvp'"
run_suite "rtl/storage/tb/sd_spi_reader_tb" bash -c "iverilog -g2001 -o '${BUILD_DIR}/sd.vvp' rtl/storage/sd_spi_reader.v rtl/storage/tb/sd_spi_reader_tb.v && vvp -N '${BUILD_DIR}/sd.vvp'"
run_suite "rtl/storage/tb/boot_sd_bridge_tb" bash -c "iverilog -g2001 -o '${BUILD_DIR}/bsd.vvp' rtl/storage/boot_sd_bridge.v rtl/storage/sd_spi_reader.v rtl/storage/tb/boot_sd_bridge_tb.v && vvp -N '${BUILD_DIR}/bsd.vvp'"
run_suite "rtl/audio/tb/audio_subsystem_tb" bash -c "iverilog -g2001 -o '${BUILD_DIR}/aud.vvp' rtl/audio/audio_subsystem.v rtl/audio/ay_3_8912.v rtl/audio/tb/audio_subsystem_tb.v && vvp -N '${BUILD_DIR}/aud.vvp'"
run_suite "boards/trhmsx_v151/sim_bringup_tb" bash -c "iverilog -g2001 -o '${BUILD_DIR}/bringup.vvp' boards/trhmsx_v151/trhmsx_bringup_top.v boards/trhmsx_v151/sim_bringup_tb.v && vvp -N '${BUILD_DIR}/bringup.vvp'"
run_suite "rtl/video/tb/video_subsystem_tb" bash -c "iverilog -g2001 -o '${BUILD_DIR}/vid.vvp' rtl/video/video_subsystem.v rtl/video/video_clock_enables.v rtl/video/video_scandoubler.v rtl/video/tb/video_subsystem_tb.v && vvp -N '${BUILD_DIR}/vid.vvp'"
run_suite "rtl/media/tb/run_checks.sh" bash rtl/media/tb/run_checks.sh
run_suite "rtl/core/tb/run_checks.sh" bash rtl/core/tb/run_checks.sh
run_suite "rtl/top/tb/run_checks.sh" bash rtl/top/tb/run_checks.sh

echo "SUMMARY: PASS=${PASS_COUNT} FAIL=${FAIL_COUNT}"
[[ "${FAIL_COUNT}" -eq 0 ]]
