#=============================================================================
# build_core_ooc.tcl -- out-of-context characterisation of the inference core
#
#   vivado -mode batch -source build_core_ooc.tcl -tclargs <part>
#
# Synthesises and implements rtl/inference.v ALONE, with no board wrapper and
# no pin constraints, to obtain core resource usage and achievable clock.
#
# Out-of-context mode is required, not optional: the engine has a 256-bit
# image bus plus control, which exceeds the user I/O of any small package.
# OOC skips I/O buffer insertion and pin placement, which is also what makes
# these numbers the right ones to quote -- they characterise the core itself
# rather than the pad ring of whichever board it is dropped into.
#
# Run from a directory containing the *_fixed_binary.txt weight files.
#=============================================================================

set PART    [lindex $argv 0]
if {$PART eq ""} { set PART xc7z010iclg225-1L }

set TOP     inference
set RTL     [file normalize ../../rtl/inference.v]
set REPORTS [file normalize ../reports]
set CLK_NS  10.0

file mkdir $REPORTS

puts "### target part: $PART"
read_verilog $RTL

#-----------------------------------------------------------------------------
# Out-of-context synthesis
#-----------------------------------------------------------------------------
synth_design -top $TOP -part $PART -mode out_of_context

create_clock -name clk -period $CLK_NS [get_ports clk]

# Budget the boundary so the reported slack reflects a realistic integration
# rather than assuming zero external delay.
set in_ports [get_ports -filter {DIRECTION == IN && NAME != "clk"}]
set_input_delay  -clock clk [expr {0.2 * $CLK_NS}] $in_ports
set_output_delay -clock clk [expr {0.2 * $CLK_NS}] [all_outputs]

report_utilization    -file $REPORTS/core_synth_utilization.rpt
report_timing_summary -file $REPORTS/core_synth_timing.rpt

#-----------------------------------------------------------------------------
# Implementation
#-----------------------------------------------------------------------------
opt_design
place_design
phys_opt_design
route_design

report_utilization               -file $REPORTS/core_impl_utilization.rpt
report_utilization -hierarchical -file $REPORTS/core_impl_utilization_hier.rpt
report_timing_summary            -file $REPORTS/core_impl_timing.rpt
report_timing -max_paths 10 -sort_by group -file $REPORTS/core_impl_paths.rpt
report_power                     -file $REPORTS/core_impl_power.rpt

#-----------------------------------------------------------------------------
# Headline numbers
#-----------------------------------------------------------------------------
set wns  [get_property SLACK [get_timing_paths -max_paths 1 -delay_type max]]
set whs  [get_property SLACK [get_timing_paths -max_paths 1 -delay_type min]]
set fmax [expr {1000.0 / ($CLK_NS - $wns)}]

set n_lut  [llength [get_cells -hier -filter {REF_NAME =~ LUT*}]]
set n_ff   [llength [get_cells -hier -filter {REF_NAME =~ FD*}]]
set n_dsp  [llength [get_cells -hier -filter {REF_NAME =~ DSP48*}]]
set n_bram [llength [get_cells -hier -filter {REF_NAME =~ RAMB*}]]

puts "==================== CORE CHARACTERISATION ===================="
puts [format "Part              : %s" $PART]
puts [format "Mode              : out-of-context (no I/O buffers)"]
puts [format "Clock constraint  : %.2f ns (%.1f MHz)" $CLK_NS [expr {1000.0/$CLK_NS}]]
puts [format "WNS (setup)       : %.3f ns" $wns]
puts [format "WHS (hold)        : %.3f ns" $whs]
puts [format "Fmax              : %.1f MHz" $fmax]
puts [format "LUTs              : %d" $n_lut]
puts [format "Flip-flops        : %d" $n_ff]
puts [format "DSP48             : %d   <- must be ~10, NOT ~5120" $n_dsp]
puts [format "Block RAM         : %d" $n_bram]
set LATENCY 290
puts [format "Latency           : %d cycles = %.3f us @ %.1f MHz" \
        $LATENCY [expr {$LATENCY/$fmax}] $fmax]
puts "=============================================================="
puts "### done"
