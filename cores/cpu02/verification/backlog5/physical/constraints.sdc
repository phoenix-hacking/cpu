# CPU2 research-technology timing experiment, in the Nangate45 library's ns/fF.
# The clock period and deliberate missing-I/O negative are set by the runner.
# Normal operation after reset is the sole mode. Asynchronous reset release,
# recovery/removal, clock-tree skew, and manufacturing signoff are not claimed.
create_clock -name cpu_clk -period $cpu2_period [get_ports clk_i]
set_clock_uncertainty -setup 0.100 [get_clocks cpu_clk]
set_clock_uncertainty -hold 0.020 [get_clocks cpu_clk]
set_clock_transition 0.050 [get_clocks cpu_clk]
set cpu2_data_inputs [get_ports {imem_req_ready_i imem_rsp_valid_i imem_rsp_rdata_i* imem_rsp_error_i dmem_req_ready_i dmem_rsp_valid_i dmem_rsp_rdata_i* dmem_rsp_error_i}]
if {!$cpu2_omit_io} {
  set_input_delay -clock cpu_clk -max 0.500 $cpu2_data_inputs
  set_input_delay -clock cpu_clk -min 0.200 $cpu2_data_inputs
  set_output_delay -clock cpu_clk -max 0.500 [all_outputs]
  set_output_delay -clock cpu_clk -min 0.000 [all_outputs]
}
set_input_transition 0.050 $cpu2_data_inputs
# Five femtofarads (0.005 pF) on every output bit, including trace/debug ports.
set_load 5.000 [all_outputs]
# Reset is declared as an external pin, then explicitly excluded in this mode.
set_input_delay -clock cpu_clk -min 0.000 [get_ports rst_ni]
set_input_delay -clock cpu_clk -max 0.000 [get_ports rst_ni]
set_case_analysis 1 [get_ports rst_ni]
set_false_path -from [get_ports rst_ni]
