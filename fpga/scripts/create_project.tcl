#=============================================================================
# create_project.tcl -- build a fresh Vivado GUI project for the Basys 3
#
#   vivado -mode batch -source create_project.tcl
#   then open  fpga/vivado_project/semeion_nn.xpr
#
# Creates a project wired to the CORRECT sources. Do not reuse the original
# ASIC.xpr: its design sources are the pre-rewrite inference.v (unsigned
# arithmetic, no FSM, no handshake) and its constraint set is empty.
#
# Device: xc7a35tcpg236-1  (Digilent Basys 3).
#   The attached board reports IDCODE 0x0362D093 = xc7a35t. The Arty A7 part
#   xc7a35ticpg236-1L shares that silicon and will also program the board, but
#   it is the industrial low-voltage speed grade, so its timing numbers are
#   pessimistic for a Basys 3. Set BOARD_PART below if you want that instead.
#=============================================================================

set BOARD_PART xc7a35tcpg236-1

set HERE     [file normalize [file dirname [info script]]]
set ROOT     [file normalize $HERE/../..]
set PROJ_DIR $ROOT/fpga/vivado_project
set PROJ     semeion_nn

file mkdir $PROJ_DIR

create_project -force $PROJ $PROJ_DIR -part $BOARD_PART

#-----------------------------------------------------------------------------
# Design sources
#-----------------------------------------------------------------------------
add_files -norecurse [list \
    $ROOT/rtl/inference.v \
    $ROOT/rtl/basys3_top.v ]

# Memory initialisation files.
#
# inference.v and basys3_top.v load these with $readmemb using bare filenames.
# Adding them to the project is what lets Vivado resolve them from inside the
# synthesis and simulation run directories -- without this, synthesis emits
# "could not open $readmem data file" and silently synthesises a network whose
# weights are all zero.
add_files -norecurse [list \
    $ROOT/data/weights/w12_fixed_binary.txt \
    $ROOT/data/weights/w23_fixed_binary.txt \
    $ROOT/data/weights/b12_fixed_binary.txt \
    $ROOT/data/weights/b23_fixed_binary.txt \
    $ROOT/data/images_data.txt \
    $ROOT/data/labels_data.txt ]

set_property file_type {Memory Initialization Files} [get_files *_fixed_binary.txt]
set_property file_type {Memory Initialization Files} [get_files *_data.txt]

#-----------------------------------------------------------------------------
# Constraints
#-----------------------------------------------------------------------------
add_files -fileset constrs_1 -norecurse $ROOT/fpga/constraints/basys3.xdc

#-----------------------------------------------------------------------------
# Simulation sources
#-----------------------------------------------------------------------------
add_files -fileset sim_1 -norecurse $ROOT/tb/tb_inference.v

#-----------------------------------------------------------------------------
# Tops
#   synthesis/implementation -> basys3_top  (board wrapper, uses the XDC)
#   simulation               -> tb_inference (full 1593-image regression)
#-----------------------------------------------------------------------------
set_property top basys3_top   [current_fileset]
set_property top tb_inference [get_filesets sim_1]

update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

puts "==============================================================="
puts " Project created: $PROJ_DIR/$PROJ.xpr"
puts " Device         : $BOARD_PART"
puts " Synthesis top  : basys3_top"
puts " Simulation top : tb_inference"
puts ""
puts " In the GUI:"
puts "   Run Simulation  -> full 1593-image run, expect 94.66 %"
puts "   Run Synthesis   -> then Run Implementation -> Generate Bitstream"
puts "   Open Hardware Manager -> Auto Connect -> Program Device"
puts "==============================================================="
