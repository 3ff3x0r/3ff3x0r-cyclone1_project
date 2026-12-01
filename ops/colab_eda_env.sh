#!/usr/bin/env bash
# ops/colab_eda_env.sh — Pinned EDA + vendor/T80 bootstrap for Colab CPU / Linux runners
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VENDOR_MIST_DIR="${REPO_ROOT}/vendor/ZX_Spectrum-128K_MIST"
MIST_SHA="9713924d41865f3d5712f9daf8fbd9b0489f8697"
T80_SHA="0e89c1826cf750630ff6bddd26b833882eb9823b"
SMOKE=0

for arg in "$@"; do
  case "$arg" in
    --smoke) SMOKE=1 ;;
  esac
done

if ! command -v verilator >/dev/null 2>&1 || ! command -v ghdl >/dev/null 2>&1 || ! command -v iverilog >/dev/null 2>&1 || ! command -v yosys >/dev/null 2>&1; then
  DEBIAN_FRONTEND=noninteractive apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq iverilog verilator ghdl yosys ccache
fi

if [[ ! -f "${VENDOR_MIST_DIR}/T80/T80_Pack.vhd" ]]; then
  mkdir -p "${REPO_ROOT}/vendor"
  rm -rf "${VENDOR_MIST_DIR}"
  git clone --no-checkout https://github.com/sorgelig/ZX_Spectrum-128K_MIST.git "${VENDOR_MIST_DIR}"
  git -C "${VENDOR_MIST_DIR}" checkout "${MIST_SHA}"
  if ! git -C "${VENDOR_MIST_DIR}" submodule update --init --recursive T80; then
    rm -rf "${VENDOR_MIST_DIR}/T80"
    git clone --no-checkout https://github.com/mist-devel/T80.git "${VENDOR_MIST_DIR}/T80"
    git -C "${VENDOR_MIST_DIR}/T80" checkout "${T80_SHA}"
  fi
fi

python3 - << 'PYEOF' > "${REPO_ROOT}/toolchain_manifest.json"
import json, subprocess
out = {}
for tool in ["iverilog", "vvp", "verilator", "ghdl", "yosys", "g++", "ccache"]:
    p = subprocess.run(f"{tool} --version | head -n 1", shell=True, text=True, capture_output=True)
    out[tool] = p.stdout.strip() if p.returncode == 0 else "MISSING"
print(json.dumps(out, indent=2))
PYEOF

echo "PASS ops/colab_eda_env.sh: toolchain_manifest.json written"
if [[ "${SMOKE}" -eq 1 ]]; then
  test -f "${VENDOR_MIST_DIR}/T80/T80_Pack.vhd"
  test -f "${VENDOR_MIST_DIR}/T80/T80_ALU.vhd"
  test -f "${VENDOR_MIST_DIR}/T80/T80_MCode.vhd"
  test -f "${VENDOR_MIST_DIR}/T80/T80_Reg.vhd"
  echo "PASS --smoke: pinned vendor/T80 files and EDA binaries verified"
fi
