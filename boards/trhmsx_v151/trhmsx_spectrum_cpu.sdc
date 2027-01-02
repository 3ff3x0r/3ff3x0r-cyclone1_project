# trhmsx_mem_fit.sdc derives PLL clocks and uncertainty first. Keep c1 and
# c0 related so TimeQuest checks both directions of the CPU bridge.
set cpu_clock [get_clocks -nocase {*memory_pll*|clk[1]}]
if {[get_collection_size $cpu_clock] != 1} {
    error "Expected one c1 CPU clock from memory_pll. Check report_clocks."
}

# Bound video_scandoubler ready_* -> scan_* descriptor capture paths so even if
# clk_vga is split from clk_sys in a future board port, the bundled descriptor
# stays within one c0 period (currently synchronous on c0 in TRHMSX v1.51).
set vga_ready_regs [get_registers -nowarn {*video_scandoubler*|ready_*}]
set vga_scan_regs  [get_registers -nowarn {*video_scandoubler*|scan_*}]
if {[get_collection_size $vga_ready_regs] > 0 && [get_collection_size $vga_scan_regs] > 0} {
    set_max_delay -from $vga_ready_regs -to $vga_scan_regs 11.640
}
