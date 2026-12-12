// CPU15 wave-one prediction validation and conservative replay boundary.
// The full CPU15 core/checkpoint and runahead integrations are separate work.
module cpu15_value_tracker #(
  parameter int ENTRIES = 4,
  parameter int OWNER_W = 128,
  parameter int AGE_W = 16,
  parameter int PC_W = 64,
  parameter int DOMAIN_W = 16,
  parameter int XLEN = 64
) (
  input  logic clk,
  input  logic rst_n,
  input  logic flush_i,

  input  logic alloc_valid_i,
  output logic alloc_ready_o,
  input  logic [OWNER_W-1:0] alloc_owner_i,
  input  logic [AGE_W-1:0] alloc_age_i,
  input  logic [PC_W-1:0] alloc_pc_i,
  input  logic [DOMAIN_W-1:0] alloc_domain_i,
  input  logic [XLEN-1:0] alloc_prediction_i,

  input  logic value_valid_i,
  output logic value_ready_o,
  input  logic [OWNER_W-1:0] value_owner_i,
  input  logic [XLEN-1:0] value_data_i,
  input  logic value_fault_i,
  output logic value_accepted_o,
  output logic value_rejected_o,

  input  logic order_valid_i,
  output logic order_ready_o,
  input  logic [OWNER_W-1:0] order_owner_i,
  input  logic order_ok_i,
  output logic order_accepted_o,
  output logic order_rejected_o,

  input  logic commit_valid_i,
  output logic commit_ready_o,
  input  logic [OWNER_W-1:0] commit_owner_i,

  input  logic [AGE_W-1:0] store_age_i,
  output logic store_allow_o,

  output logic replay_valid_o,
  input  logic replay_ready_i,
  output logic [OWNER_W-1:0] replay_restart_owner_o,
  output logic [AGE_W-1:0] replay_restart_age_o,
  output logic [PC_W-1:0] replay_restart_pc_o,
  output logic [OWNER_W-1:0] replay_failed_owner_o,
  output logic [1:0] replay_reason_o,

  output logic train_valid_o,
  output logic [OWNER_W-1:0] train_owner_o,
  output logic [PC_W-1:0] train_pc_o,
  output logic [DOMAIN_W-1:0] train_domain_o,
  output logic [XLEN-1:0] train_value_o,
  output logic [$clog2(ENTRIES+1)-1:0] live_count_o
);
  localparam int INDEX_W = (ENTRIES < 2) ? 1 : $clog2(ENTRIES);
  localparam logic [1:0] REPLAY_VALUE = 2'd1;
  localparam logic [1:0] REPLAY_ORDER = 2'd2;
  localparam logic [1:0] REPLAY_FAULT = 2'd3;

  logic valid_q [ENTRIES];
  logic [OWNER_W-1:0] owner_q [ENTRIES];
  logic [AGE_W-1:0] age_q [ENTRIES];
  logic [PC_W-1:0] pc_q [ENTRIES];
  logic [DOMAIN_W-1:0] domain_q [ENTRIES];
  logic [XLEN-1:0] prediction_q [ENTRIES];
  logic value_seen_q [ENTRIES];
  logic [XLEN-1:0] actual_q [ENTRIES];
  logic fault_q [ENTRIES];
  logic order_seen_q [ENTRIES];
  logic order_legal_q [ENTRIES];

  logic replay_valid_q;
  logic [OWNER_W-1:0] replay_restart_owner_q;
  logic [AGE_W-1:0] replay_restart_age_q;
  logic [PC_W-1:0] replay_restart_pc_q;
  logic [OWNER_W-1:0] replay_failed_owner_q;
  logic [1:0] replay_reason_q;

  int free_index;
  int oldest_index;
  int value_index;
  int order_index;
  int commit_index;
  logic [INDEX_W-1:0] failure_index;
  logic duplicate_owner;
  logic age_monotonic;
  logic store_blocked;
  logic active;
  logic failure_now;
  logic [1:0] failure_reason;

`ifndef SYNTHESIS
  initial begin
    if (ENTRIES < 1 || OWNER_W < 1 || AGE_W < 1 || PC_W < 1 ||
        DOMAIN_W < 1 || XLEN < 1)
      $fatal(1, "CPU15_TRACKER_PARAMETERS");
  end
`endif

  always_comb begin
    free_index = -1;
    oldest_index = -1;
    value_index = -1;
    order_index = -1;
    commit_index = -1;
    live_count_o = '0;
    duplicate_owner = 1'b0;
    age_monotonic = 1'b1;
    store_blocked = 1'b0;

    for (int i = 0; i < ENTRIES; i++) begin
      if (valid_q[i]) begin
        live_count_o = live_count_o + 1'b1;
        if (oldest_index < 0)
          oldest_index = i;
        else if (age_q[i] < age_q[oldest_index])
          oldest_index = i;
        if (owner_q[i] == alloc_owner_i)
          duplicate_owner = 1'b1;
        if (alloc_age_i <= age_q[i])
          age_monotonic = 1'b0;
        if (age_q[i] <= store_age_i)
          store_blocked = 1'b1;
        // CPU15_MUTATION_ANCHOR_FULL_OWNER_VALUE: compare the entire tuple.
        if (owner_q[i] == value_owner_i)
          value_index = i;
        if (owner_q[i] == order_owner_i)
          order_index = i;
        if (owner_q[i] == commit_owner_i)
          commit_index = i;
      end else if (free_index < 0) begin
        free_index = i;
      end
    end

    active = rst_n && !flush_i && !replay_valid_q;
    value_ready_o = active;
    order_ready_o = active;
    value_accepted_o = 1'b0;
    value_rejected_o = 1'b0;
    order_accepted_o = 1'b0;
    order_rejected_o = 1'b0;

    // Invalid and duplicate transport completions are consumed but cannot
    // validate, train, or alter any live owner.
    if (value_valid_i && value_ready_o) begin
      if (value_index >= 0) begin
        if (!value_seen_q[value_index])
          value_accepted_o = 1'b1;
        else
          value_rejected_o = 1'b1;
      end else begin
        value_rejected_o = 1'b1;
      end
    end

    if (order_valid_i && order_ready_o) begin
      if (order_index >= 0) begin
        // A later violation may revoke a previously legal observation.
        if (!order_seen_q[order_index] ||
            (order_legal_q[order_index] && !order_ok_i))
          order_accepted_o = 1'b1;
        else
          order_rejected_o = 1'b1;
      end else begin
        order_rejected_o = 1'b1;
      end
    end

    failure_now = 1'b0;
    failure_index = '0;
    failure_reason = '0;
    if (value_accepted_o) begin
      if (value_fault_i || value_data_i != prediction_q[value_index]) begin
        failure_now = 1'b1;
        failure_index = INDEX_W'(value_index);
        failure_reason = value_fault_i ? REPLAY_FAULT : REPLAY_VALUE;
      end
    end
    if (order_accepted_o && !order_ok_i) begin
      if (!failure_now) begin
        failure_now = 1'b1;
        failure_index = INDEX_W'(order_index);
        failure_reason = REPLAY_ORDER;
      end else if (age_q[order_index] < age_q[failure_index]) begin
        failure_index = INDEX_W'(order_index);
        failure_reason = REPLAY_ORDER;
      end else if (age_q[order_index] == age_q[failure_index] &&
                   failure_reason == REPLAY_VALUE) begin
        failure_index = INDEX_W'(order_index);
        failure_reason = REPLAY_ORDER;
      end
    end

    alloc_ready_o = active && !failure_now && free_index >= 0 &&
                    !duplicate_owner && age_monotonic;
    commit_ready_o = 1'b0;
    if (active && !failure_now && commit_index >= 0 &&
        commit_index == oldest_index) begin
      // CPU15_MUTATION_ANCHOR_ORDER_GATE: real equality is insufficient.
      commit_ready_o = value_seen_q[commit_index] && !fault_q[commit_index] &&
                       actual_q[commit_index] == prediction_q[commit_index] &&
                       order_seen_q[commit_index] && order_legal_q[commit_index];
    end
    store_allow_o = active && !failure_now && !store_blocked &&
                    !(alloc_valid_i && alloc_ready_o && alloc_age_i <= store_age_i);

    train_valid_o = commit_valid_i && commit_ready_o;
    train_owner_o = '0;
    train_pc_o = '0;
    train_domain_o = '0;
    train_value_o = '0;
    if (train_valid_o) begin
      train_owner_o = owner_q[commit_index];
      train_pc_o = pc_q[commit_index];
      train_domain_o = domain_q[commit_index];
      train_value_o = actual_q[commit_index];
    end

    replay_valid_o = replay_valid_q && rst_n && !flush_i;
    replay_restart_owner_o = replay_restart_owner_q;
    replay_restart_age_o = replay_restart_age_q;
    replay_restart_pc_o = replay_restart_pc_q;
    replay_failed_owner_o = replay_failed_owner_q;
    replay_reason_o = replay_reason_q;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      replay_valid_q <= 1'b0;
      replay_restart_owner_q <= '0;
      replay_restart_age_q <= '0;
      replay_restart_pc_q <= '0;
      replay_failed_owner_q <= '0;
      replay_reason_q <= '0;
      for (int i = 0; i < ENTRIES; i++) begin
        valid_q[i] <= 1'b0;
        owner_q[i] <= '0;
        age_q[i] <= '0;
        pc_q[i] <= '0;
        domain_q[i] <= '0;
        prediction_q[i] <= '0;
        value_seen_q[i] <= 1'b0;
        actual_q[i] <= '0;
        fault_q[i] <= 1'b0;
        order_seen_q[i] <= 1'b0;
        order_legal_q[i] <= 1'b0;
      end
    end else if (flush_i || (replay_valid_q && replay_ready_i)) begin
      replay_valid_q <= 1'b0;
      replay_restart_owner_q <= '0;
      replay_restart_age_q <= '0;
      replay_restart_pc_q <= '0;
      replay_failed_owner_q <= '0;
      replay_reason_q <= '0;
      for (int i = 0; i < ENTRIES; i++) begin
        valid_q[i] <= 1'b0;
        owner_q[i] <= '0;
        age_q[i] <= '0;
        pc_q[i] <= '0;
        domain_q[i] <= '0;
        prediction_q[i] <= '0;
        value_seen_q[i] <= 1'b0;
        actual_q[i] <= '0;
        fault_q[i] <= 1'b0;
        order_seen_q[i] <= 1'b0;
        order_legal_q[i] <= 1'b0;
      end
    end else if (!replay_valid_q) begin
      if (value_accepted_o) begin
        value_seen_q[value_index] <= 1'b1;
        actual_q[value_index] <= value_data_i;
        fault_q[value_index] <= value_fault_i;
      end
      if (order_accepted_o) begin
        order_seen_q[order_index] <= 1'b1;
        order_legal_q[order_index] <= order_ok_i;
      end
      if (train_valid_o) begin
        valid_q[commit_index] <= 1'b0;
        owner_q[commit_index] <= '0;
        age_q[commit_index] <= '0;
        pc_q[commit_index] <= '0;
        domain_q[commit_index] <= '0;
        prediction_q[commit_index] <= '0;
        value_seen_q[commit_index] <= 1'b0;
        actual_q[commit_index] <= '0;
        fault_q[commit_index] <= 1'b0;
        order_seen_q[commit_index] <= 1'b0;
        order_legal_q[commit_index] <= 1'b0;
      end
      if (alloc_valid_i && alloc_ready_o) begin
        valid_q[free_index] <= 1'b1;
        owner_q[free_index] <= alloc_owner_i;
        age_q[free_index] <= alloc_age_i;
        pc_q[free_index] <= alloc_pc_i;
        domain_q[free_index] <= alloc_domain_i;
        prediction_q[free_index] <= alloc_prediction_i;
        value_seen_q[free_index] <= 1'b0;
        actual_q[free_index] <= '0;
        fault_q[free_index] <= 1'b0;
        order_seen_q[free_index] <= 1'b0;
        order_legal_q[free_index] <= 1'b0;
      end
      if (failure_now) begin
        replay_valid_q <= 1'b1;
        replay_restart_owner_q <= owner_q[oldest_index];
        replay_restart_age_q <= age_q[oldest_index];
        replay_restart_pc_q <= pc_q[oldest_index];
        replay_failed_owner_q <= owner_q[failure_index];
        replay_reason_q <= failure_reason;
      end
    end
  end
endmodule
