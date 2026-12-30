#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
build=$(mktemp -d "${TMPDIR:-/tmp}/trhmsx-beta.XXXXXX")
trap 'rm -rf -- "$build"' EXIT

# Use the project's RTL file list without the board wrapper or PLLs.
board=boards/trhmsx_v151
mapfile -t rtl < <(awk -v root="$board/" '
    $2 == "-name" && $3 == "VERILOG_FILE" && $4 ~ /^\.\.\/\.\.\/rtl\// {
        print root $4
    }
' "$board/trhmsx_spectrum.qsf")

donor=vendor/ZX_Spectrum-128K_MIST/T80
opts=(--std=93 -fsynopsys -fexplicit --syn-binding --workdir="$build")
ghdl -a "${opts[@]}" -Werror -Wno-hide "$donor"/T80_{Pack,ALU,MCode,Reg}.vhd \
    rtl/core/T80.vhd rtl/core/T80pa.vhd
ghdl -a --std=93 --workdir="$build" -Werror rtl/core/spectrum_cpu.vhd
ghdl synth "${opts[@]}" -Werror --latches --out=verilog spectrum_cpu > "$build/cpu.v"

iverilog -g2012 -s beta_top_tb -o "$build/beta_top.vvp" \
    "${rtl[@]}" "$build/cpu.v" rtl/memory/tb/sdram_x16_model.v \
    rtl/core/tb/cpu_clock_model.v tests/beta/beta_top_tb.v
vvp -N "$build/beta_top.vvp" "+cpu_align=${CPU_ALIGNMENT:-0}"
