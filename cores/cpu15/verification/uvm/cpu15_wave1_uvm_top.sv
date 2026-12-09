`timescale 1ns/1ps
module cpu15_wave1_uvm_top;
  import uvm_pkg::*;
  import cpu15_wave1_types_pkg::*;
  import cpu15_wave1_uvm_pkg::*;
  cpu15_wave1_if controls();
  wire t_train_valid;
  wire [127:0] t_train_owner;
  wire [63:0] t_train_pc,t_train_value;
  wire [15:0] t_train_domain;
  assign controls.observed.train_valid=t_train_valid;
  assign controls.observed.train_owner=t_train_owner;
  assign controls.observed.train_pc=t_train_pc;
  assign controls.observed.train_domain=t_train_domain;
  assign controls.observed.train_value=t_train_value;
  wire p_train = controls.drive.link_train ? t_train_valid : controls.drive.p_train;
  wire p_commit = controls.drive.link_train ? 1'b1 : controls.drive.p_committed;
  wire p_actual = controls.drive.link_train ? 1'b1 : controls.drive.p_actual;
  wire p_order = controls.drive.link_train ? 1'b1 : controls.drive.p_order;
  wire p_squash = controls.drive.link_train ? 1'b0 : controls.drive.p_squashed;
  wire [63:0] p_pc = controls.drive.link_train ? t_train_pc : controls.drive.p_train_pc;
  wire [15:0] p_domain = controls.drive.link_train ? t_train_domain : controls.drive.p_train_domain;
  wire [63:0] p_value = controls.drive.link_train ? t_train_value : controls.drive.p_value;
  cpu15_value_predictor #(.ENTRIES(PRED_ENTRIES),.CONF_BITS(2),.THRESHOLD(THRESHOLD)) predictor (
    .clk(controls.clk),.rst_n(controls.drive.rst_n),.enable_i(controls.drive.p_enable),
    .lookup_valid_i(controls.drive.p_lookup),.lookup_pc_i(controls.drive.p_lookup_pc),
    .lookup_domain_i(controls.drive.p_lookup_domain),.lookup_hit_o(controls.observed.p_hit),
    .predict_valid_o(controls.observed.p_predict),.predict_value_o(controls.observed.p_value),
    .confidence_o(controls.observed.p_confidence),.train_valid_i(p_train),.train_committed_i(p_commit),
    .train_value_valid_i(p_actual),.train_order_valid_i(p_order),.train_squashed_i(p_squash),
    .train_pc_i(p_pc),.train_domain_i(p_domain),.train_value_i(p_value),
    .flush_all_i(controls.drive.p_flush_all),.flush_domain_valid_i(controls.drive.p_flush_domain),
    .flush_domain_i(controls.drive.p_flush_domain_id),.train_accepted_o(controls.observed.p_train_accepted)
  );
  cpu15_value_tracker #(.ENTRIES(TRACK_ENTRIES),.AGE_W(AGE_W)) tracker (
    .clk(controls.clk),.rst_n(controls.drive.rst_n),.flush_i(controls.drive.t_flush),
    .alloc_valid_i(controls.drive.alloc_valid),.alloc_ready_o(controls.observed.alloc_ready),
    .alloc_owner_i(controls.drive.alloc_owner),.alloc_age_i(controls.drive.alloc_age),
    .alloc_pc_i(controls.drive.alloc_pc),.alloc_domain_i(controls.drive.alloc_domain),
    .alloc_prediction_i(controls.drive.prediction),
    .value_valid_i(controls.drive.value_valid),.value_ready_o(controls.observed.value_ready),
    .value_owner_i(controls.drive.value_owner),.value_data_i(controls.drive.value_data),
    .value_fault_i(controls.drive.value_fault),.value_accepted_o(controls.observed.value_accepted),
    .value_rejected_o(controls.observed.value_rejected),
    .order_valid_i(controls.drive.order_valid),.order_ready_o(controls.observed.order_ready),
    .order_owner_i(controls.drive.order_owner),.order_ok_i(controls.drive.order_ok),
    .order_accepted_o(controls.observed.order_accepted),.order_rejected_o(controls.observed.order_rejected),
    .commit_valid_i(controls.drive.commit_valid),.commit_ready_o(controls.observed.commit_ready),
    .commit_owner_i(controls.drive.commit_owner),.store_age_i(controls.drive.store_age),
    .store_allow_o(controls.observed.store_allow),.replay_valid_o(controls.observed.replay_valid),
    .replay_ready_i(controls.drive.replay_ready),.replay_restart_owner_o(controls.observed.replay_restart_owner),
    .replay_restart_age_o(controls.observed.replay_restart_age),.replay_restart_pc_o(controls.observed.replay_restart_pc),
    .replay_failed_owner_o(controls.observed.replay_failed_owner),.replay_reason_o(controls.observed.replay_reason),
    .train_valid_o(t_train_valid),.train_owner_o(t_train_owner),
    .train_pc_o(t_train_pc),.train_domain_o(t_train_domain),
    .train_value_o(t_train_value),.live_count_o(controls.observed.live_count)
  );
  initial begin
    uvm_config_db#(virtual cpu15_wave1_if)::set(null,"*","vif",controls);
    run_test("cpu15_wave1_test");
  end
  initial begin
    #2000000;
    $fatal(1,"CPU15_W1_WATCHDOG");
  end
endmodule
