#=============================================================================
# build_fpga.tcl -- non-project batch flow for the Basys 3
#                   RTL -> synthesis -> P&R -> bitstream -> reports
#
#   vivado -mode batch -source build_fpga.tcl
#
# Run from a directory containing images_data.txt, labels_data.txt and the
# *_fixed_binary.txt weight files: inference.v and basys3_top.v resolve their
# $readmemb paths relative to the launch directory.
#
# Board  : Digilent Basys 3
# Device : xc7a35tcpg236-1  (Artix-7 35T, CPG236, speed grade -1)
#=============================================================================

set PART      xc7a35tcpg236-1
set TOP       basys3_top
set RTL_DIR   [file normalize ../../rtl]
set XDC       [file normalize ../constraints/basys3.xdc]
set REPORTS   [file normalize ../reports]
set BITDIR    [file normalize ../bitstream]

file mkdir $REPORTS
file mkdir $BITDIR

puts "### reading RTL"
read_verilog [list $RTL_DIR/inference.v $RTL_DIR/basys3_top.v]
read_xdc     $XDC

#-----------------------------------------------------------------------------
# Synthesis  (real synthesis -- not synth_design -lint)
#-----------------------------------------------------------------------------
puts "### synth_design"
synth_design -top $TOP -part $PART

report_utilization    -file $REPORTS/synth_utilization.rpt
report_timing_summary -file $REPORTS/synth_timing.rpt
write_checkpoint -force $REPORTS/post_synth.dcp

#-----------------------------------------------------------------------------
# Implementation
#-----------------------------------------------------------------------------
puts "### opt_design";    opt_design
puts "### place_design";  place_design
puts "### phys_opt";      phys_opt_design
puts "### route_design";  route_design

#-----------------------------------------------------------------------------
# Reports
#-----------------------------------------------------------------------------
report_utilization               -file $REPORTS/impl_utilization.rpt
report_utilization -hierarchical -file $REPORTS/impl_utilization_hier.rpt
report_timing_summary            -file $REPORTS/impl_timing.rpt
report_timing -max_paths 10 -sort_by group -file $REPORTS/impl_timing_paths.rpt
report_power                     -file $REPORTS/impl_power.rpt
report_drc                       -file $REPORTS/impl_drc.rpt
report_clock_utilization         -file $REPORTS/impl_clock.rpt
write_checkpoint -force $REPORTS/post_route.dcp

#-----------------------------------------------------------------------------
# Bitstream
#-----------------------------------------------------------------------------
puts "### write_bitstream"
write_bitstream -force $BITDIR/inference_basys3.bit

#-----------------------------------------------------------------------------
# Headline numbers into the log
#-----------------------------------------------------------------------------
set wns  [get_property SLACK [get_timing_paths -max_paths 1 -delay_type max]]
set whs  [get_property SLACK [get_timing_paths -max_paths 1 -delay_type min]]
set per  10.0
set fmax [expr {1000.0 / ($per - $wns)}]

puts "==================== BASYS 3 IMPLEMENTATION SUMMARY ===================="
puts [format "Device            : %s" $PART]
puts [format "Clock constraint  : %.2f ns (%.1f MHz)" $per [expr {1000.0/$per}]]
puts [format "WNS (setup)       : %.3f ns" $wns]
puts [format "WHS (hold)        : %.3f ns" $whs]
puts [format "Fmax              : %.1f MHz" $fmax]
puts [format "Latency           : 290 cycles = %.2f us @ 100 MHz" [expr {290.0/100.0}]]
puts "Bitstream         : $BITDIR/inference_basys3.bit"
puts "Utilization       : $REPORTS/impl_utilization.rpt"
puts "======================================================================="

puts "### done"
