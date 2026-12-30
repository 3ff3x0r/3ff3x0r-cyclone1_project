#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$repo_root"

build=$(mktemp -d "${TMPDIR:-/tmp}/phase3_storage_check.XXXXXX")
trap 'rm -rf -- "$build"' EXIT

cat > "$build/cyclone_asmiblock.v" <<'EOF'
(* blackbox *)
module cyclone_asmiblock (
    input  wire dclkin,
    input  wire scein,
    input  wire sdoin,
    input  wire oe,
    output wire data0out
);
    wire unused = &{1'b0, dclkin, scein, sdoin, oe};
    assign data0out = 1'b1;
endmodule
EOF

# 1. Verilator Verilog-2001 -Wall lint
verilator --lint-only -Wall --language 1364-2001 rtl/storage/raw_spi_master.v
verilator --lint-only -Wall --language 1364-2001 rtl/storage/boot_spi_bridge.v
verilator --lint-only -Wall --language 1364-2001 "-GSIM_MODEL=1'b1" rtl/storage/epcs_asmi_bridge.v
verilator --lint-only -Wall --language 1364-2001 "-GSIM_MODEL=1'b0" \
    --top-module epcs_asmi_bridge rtl/storage/epcs_asmi_bridge.v "$build/cyclone_asmiblock.v"
printf 'PASS Phase 3 storage Verilog-2001 lint (raw_spi_master, boot_spi_bridge, epcs_asmi_bridge SIM=0/1)\n'

# 2. Yosys structural checks (0 loops, 0 latches) + LUT4/FF cell stats
yosys -q -p "
    read_verilog rtl/storage/raw_spi_master.v;
    hierarchy -check -top raw_spi_master;
    proc; opt; check -assert; scc -expect 0;
    select -assert-none t:\$dlatch t:\$adlatch t:\$dlatchsr t:\$_DLATCH*
"
yosys -q -p "
    read_verilog rtl/storage/boot_spi_bridge.v;
    hierarchy -check -top boot_spi_bridge;
    proc; opt; check -assert; scc -expect 0;
    select -assert-none t:\$dlatch t:\$adlatch t:\$dlatchsr t:\$_DLATCH*
"
yosys -q -p "
    read_verilog rtl/storage/epcs_asmi_bridge.v;
    hierarchy -check -top epcs_asmi_bridge -chparam SIM_MODEL 1;
    proc; opt; check -assert; scc -expect 0;
    select -assert-none t:\$dlatch t:\$adlatch t:\$dlatchsr t:\$_DLATCH*
"
yosys -q -p "
    read_verilog rtl/storage/epcs_asmi_bridge.v $build/cyclone_asmiblock.v;
    hierarchy -check -top epcs_asmi_bridge -chparam SIM_MODEL 0;
    proc; opt; check -assert; scc -expect 0;
    select -assert-none t:\$dlatch t:\$adlatch t:\$dlatchsr t:\$_DLATCH*
"
printf 'PASS Phase 3 storage Yosys checks (0 loops, 0 latches)\n'

# 3. Icarus Verilog-2001 unit testbenches
iverilog -g2001 -s raw_spi_master_tb -o "$build/raw_spi_master.vvp" \
    rtl/storage/raw_spi_master.v rtl/storage/tb/raw_spi_master_tb.v
vvp -N "$build/raw_spi_master.vvp"

iverilog -g2001 -s boot_spi_bridge_tb -o "$build/boot_spi_bridge.vvp" \
    rtl/storage/boot_spi_bridge.v rtl/storage/raw_spi_master.v rtl/storage/tb/boot_spi_bridge_tb.v
vvp -N "$build/boot_spi_bridge.vvp"

iverilog -g2001 -s epcs_asmi_bridge_tb -o "$build/epcs_asmi_bridge.vvp" \
    rtl/storage/epcs_asmi_bridge.v rtl/storage/tb/epcs_asmi_bridge_tb.v
vvp -N "$build/epcs_asmi_bridge.vvp"

iverilog -g2001 -s boot_loader_regs_tb -o "$build/boot_loader_regs.vvp" \
    rtl/storage/boot_loader_regs.v rtl/storage/tb/boot_loader_regs_tb.v
vvp -N "$build/boot_loader_regs.vvp"
