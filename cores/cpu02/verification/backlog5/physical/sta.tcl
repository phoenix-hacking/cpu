# Analyze one already placed design. Deliberate negatives reuse its exact ODB.
set pdk $::env(CPU2_PDK)
set build $::env(CPU2_BUILD)
set evidence $::env(CPU2_PHYSICAL_SOURCE)
set scenario $::env(CPU2_SCENARIO)
read_liberty $pdk/NangateOpenCellLibrary_typical.lib
read_lef $pdk/NangateOpenCellLibrary.tech.lef
read_lef $pdk/NangateOpenCellLibrary.macro.lef
read_def $build/placed.def
set cpu2_period 20.000
set cpu2_omit_io 0
if {$scenario == "tight-clock"} {set cpu2_period 0.200}
if {$scenario == "missing-io"} {set cpu2_omit_io 1}
source $evidence/constraints.sdc
source $pdk/setRC.tcl
if {$scenario == "four-times-wire-rc"} {
  # Same placed netlist and cells; only the physical signal-wire model changes.
  set_wire_rc -signal -resistance 0.01428588 -capacitance 0.415924
}
estimate_parasitics -placement
puts "CPU2_SCENARIO $scenario"
puts "CPU2_PARASITIC_ANNOTATION_BEGIN"
report_parasitic_annotation -report_unannotated
puts "CPU2_PARASITIC_ANNOTATION_END"
puts "CPU2_CLOCK_PERIOD_NS $cpu2_period"
puts "CPU2_DATA_INPUT_BITS [llength $cpu2_data_inputs]"
puts "CPU2_OUTPUT_BITS [llength [all_outputs]]"
# OpenSTA includes asynchronous RN pins in -data_pins. Exclude only the
# independently enumerated asynchronous-reset pins, already declared inactive.
proc cpu2_data_pin_count {clocked} {
  set asynchronous [dict create]
  foreach pin [all_registers -async_pins] {
    dict set asynchronous [get_full_name $pin] 1
  }
  if {$clocked} {
    set pins [all_registers -clock cpu_clk -data_pins]
  } else {
    set pins [all_registers -data_pins]
  }
  set names {}
  foreach pin $pins {
    set name [get_full_name $pin]
    if {![dict exists $asynchronous $name]} {lappend names $name}
  }
  return [llength [lsort -unique $names]]
}
puts "CPU2_REGISTER_DATA_PINS [cpu2_data_pin_count 0]"
puts "CPU2_CLOCKED_REGISTER_DATA_PINS [cpu2_data_pin_count 1]"
puts "CPU2_ASYNC_RESET_PINS [llength [all_registers -async_pins]]"
puts "CPU2_CHECK_SETUP_BEGIN"
check_setup -verbose
puts "CPU2_CHECK_SETUP_END"
report_worst_slack -max -digits 6
report_worst_slack -min -digits 6
report_tns -digits 6
report_checks -path_delay max -format full_clock_expanded -fields {capacitance slew input_pin net} -group_count 5 -digits 6
report_checks -path_delay min -format full_clock_expanded -fields {capacitance slew input_pin net} -group_count 5 -digits 6
puts "CPU2_DESIGN_RULE_CHECKS_BEGIN"
report_check_types -violators -max_slew -max_capacitance -max_fanout -digits 6
puts "CPU2_DESIGN_RULE_CHECKS_END"
# Archive the worst max/min path to every constrained endpoint, not just WNS.
set f [open $build/$scenario-paths.tsv w]
puts $f "delay\tstartpoint\tendpoint\tslack_ns"
foreach delay {max min} {
  set paths [find_timing_paths -path_delay $delay -group_count 100000 -endpoint_count 1]
  puts "CPU2_PATH_COUNT $delay [llength $paths]"
  foreach p $paths {
    puts $f "$delay\t[get_full_name [get_property $p startpoint]]\t[get_full_name [get_property $p endpoint]]\t[get_property $p slack]"
  }
}
close $f
puts "CPU2_STA_COMPLETE $scenario"
exit
