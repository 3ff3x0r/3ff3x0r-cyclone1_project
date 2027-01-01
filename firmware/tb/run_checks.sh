#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$repo_root"

donor=${T80_DIR:-vendor/ZX_Spectrum-128K_MIST/T80}
if [[ -z ${T80_DIR:-} && ! -f "$donor/T80_Pack.vhd" ]] &&
   common_git_dir=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
    # The ignored vendor tree may live in the primary checkout of a worktree.
    donor="$(dirname "$common_git_dir")/$donor"
fi
if [[ ! -f "$donor/T80_Pack.vhd" ]]; then
    printf 'T80 sources missing at %s. Set T80_DIR to the pinned checkout from docs/VENDOR_INVENTORY.md.\n' "$donor" >&2
    exit 1
fi

build=$(mktemp -d "${TMPDIR:-/tmp}/tk90x_boot_check.XXXXXX")
trap 'rm -rf -- "$build"' EXIT
ghdl_opts=(--std=93 -fsynopsys -fexplicit --syn-binding)
ghdl -a "${ghdl_opts[@]}" --workdir="$build" -Werror -Wno-hide \
    "$donor"/T80_{Pack,ALU,MCode,Reg}.vhd rtl/core/T80.vhd rtl/core/T80pa.vhd
ghdl -a --std=93 --workdir="$build" -Werror rtl/core/spectrum_cpu.vhd
ghdl synth "${ghdl_opts[@]}" -Werror --workdir="$build" --latches \
    --out=verilog spectrum_cpu > "$build/cpu_netlist.v"

# Lint the Verilog bench and RTL against the CPU interface. Icarus below
# executes the synthesized VHDL CPU.
awk '
    /^module spectrum_cpu([[:space:]]|$)/ { copying = 1 }
    copying { print }
    copying && /\);[[:space:]]*$/ { exit }
' "$build/cpu_netlist.v" > "$build/spectrum_cpu.v"
cat >> "$build/spectrum_cpu.v" <<'VERILOG'
    wire unused_inputs = &{clk_sys, reset_n, ce_p, ce_n, int_n, data_in};
    assign {m1_n, mreq_n, iorq_n, rd_n, wr_n, rfsh_n} = 6'b111111;
    assign read_on_neg = 1'b0;
    assign addr = 16'd0;
    assign data_out = 8'd0;
endmodule
VERILOG

sources=(
    rtl/core/{core_subsystem,cpu_clock_bridge,spectrum_mmu,next_sprites,next_tilemap,spectrum_io,spectrum_ula}.v
    rtl/core/tb/cpu_clock_model.v
    rtl/top/boot_bus_adapter.v
    rtl/storage/{boot_sd_bridge,sd_spi_reader}.v
    firmware/tb/boot_raw_tk90x_tb.v
)
verilator --lint-only -Wall --timing --top-module boot_raw_tk90x_tb \
    -Wno-PINCONNECTEMPTY -Wno-TIMESCALEMOD -Wno-BLKSEQ -Wno-SYNCASYNCNET -Wno-ZERODLY \
    "${sources[@]}" "$build/spectrum_cpu.v"

iverilog -g2012 -s boot_raw_tk90x_tb -o "$build/boot_raw_tk90x.vvp" \
    "${sources[@]}" "$build/cpu_netlist.v"
run=(vvp -i -N "$build/boot_raw_tk90x.vvp" "+cpu_align=${CPU_ALIGNMENT:-0}")

# The successful boot and commit rejection each transfer all 32 sectors.
# Run them in independent simulators so they can use separate host cores.
"${run[@]}" +commit_rejection &
commit_test_pid=$!
status=0
"${run[@]}" || status=$?
wait "$commit_test_pid" || status=$?
exit "$status"
