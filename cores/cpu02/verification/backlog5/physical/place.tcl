# Full production cpu02_core: no formal cutpoints or removed debug interfaces.
set pdk $::env(CPU2_PDK)
set build $::env(CPU2_BUILD)
set evidence $::env(CPU2_PHYSICAL_SOURCE)
read_liberty $pdk/NangateOpenCellLibrary_typical.lib
read_lef $pdk/NangateOpenCellLibrary.tech.lef
read_lef $pdk/NangateOpenCellLibrary.macro.lef
read_verilog $build/cpu02-mapped.v
link_design cpu02_core
set cpu2_period 20.000
set cpu2_omit_io 0
source $evidence/constraints.sdc
initialize_floorplan -utilization 35 -aspect_ratio 1 -core_space 5 -site FreePDK45_38x28_10R_NP_162NW_34O
source $pdk/make_tracks.tcl
source $pdk/setRC.tcl
place_pins -hor_layers metal3 -ver_layers metal2 -random_seed 42
global_placement -density 0.45 -initial_place_max_iter 10
detailed_placement
estimate_parasitics -placement
# Cell sizing/buffering is necessary to keep slew/capacitance inside the
# characterized library range. Retain all ports and re-legalize the additions.
buffer_ports -inputs
buffer_ports -outputs
repair_design -slew_margin 20 -cap_margin 20 -max_utilization 60
detailed_placement
estimate_parasitics -placement
repair_design -slew_margin 20 -cap_margin 20 -max_utilization 60
detailed_placement
check_placement -verbose
estimate_parasitics -placement
write_db $build/placed.odb
write_def $build/placed.def
write_verilog $build/placed.v
report_design_area
puts "CPU2_PLACEMENT_COMPLETE"
exit
