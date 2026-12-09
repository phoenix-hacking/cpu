// Independent public-event ghost map keyed by nonreused abstract owner labels.
module cpu15_formal_tracker (
    input logic clk,
    input logic reset_request_i,
    input logic flush_i,
    input logic request_alloc_i,
    input logic [2:0] alloc_age_i,
    input logic [3:0] alloc_pc_i,
    input logic [1:0] alloc_domain_i,
    input logic [3:0] alloc_prediction_i,
    input logic value_valid_i,
    input logic [3:0] value_owner_i,
    input logic [3:0] value_data_i,
    input logic value_fault_i,
    input logic order_valid_i,
    input logic [3:0] order_owner_i,
    input logic order_ok_i,
    input logic commit_valid_i,
    input logic [3:0] commit_owner_i,
    input logic [2:0] store_age_i,
    input logic replay_ready_i,
    output logic [5:0] formal_seen = 0
);
    logic [4:0] cycle = 0;
    logic [4:0] next_owner = 1;
    wire rst_n = cycle != 0 && !reset_request_i;
    wire alloc_valid = request_alloc_i && next_owner < 16;
    wire [3:0] alloc_owner = next_owner[3:0];
    always_ff @(posedge clk) if (cycle != 31) cycle <= cycle + 1'b1;

    logic alloc_ready, value_ready, value_accepted, value_rejected;
    logic order_ready, order_accepted, order_rejected, commit_ready, store_allow;
    logic replay_valid, train_valid;
    logic [3:0] replay_restart_owner, replay_restart_pc, replay_failed_owner;
    logic [2:0] replay_restart_age;
    logic [1:0] replay_reason;
    logic [3:0] train_owner, train_pc, train_value;
    logic [1:0] train_domain, live_count;
    cpu15_value_tracker #(.ENTRIES(2), .OWNER_W(4), .AGE_W(3),
        .PC_W(4), .DOMAIN_W(2), .XLEN(4)) dut (
        .clk(clk), .rst_n(rst_n), .flush_i(flush_i),
        .alloc_valid_i(alloc_valid), .alloc_ready_o(alloc_ready),
        .alloc_owner_i(alloc_owner), .alloc_age_i(alloc_age_i),
        .alloc_pc_i(alloc_pc_i), .alloc_domain_i(alloc_domain_i),
        .alloc_prediction_i(alloc_prediction_i),
        .value_valid_i(value_valid_i), .value_ready_o(value_ready),
        .value_owner_i(value_owner_i), .value_data_i(value_data_i),
        .value_fault_i(value_fault_i), .value_accepted_o(value_accepted),
        .value_rejected_o(value_rejected), .order_valid_i(order_valid_i),
        .order_ready_o(order_ready), .order_owner_i(order_owner_i),
        .order_ok_i(order_ok_i), .order_accepted_o(order_accepted),
        .order_rejected_o(order_rejected), .commit_valid_i(commit_valid_i),
        .commit_ready_o(commit_ready), .commit_owner_i(commit_owner_i),
        .store_age_i(store_age_i), .store_allow_o(store_allow),
        .replay_valid_o(replay_valid), .replay_ready_i(replay_ready_i),
        .replay_restart_owner_o(replay_restart_owner),
        .replay_restart_age_o(replay_restart_age),
        .replay_restart_pc_o(replay_restart_pc),
        .replay_failed_owner_o(replay_failed_owner), .replay_reason_o(replay_reason),
        .train_valid_o(train_valid), .train_owner_o(train_owner), .train_pc_o(train_pc),
        .train_domain_o(train_domain), .train_value_o(train_value), .live_count_o(live_count)
    );

    logic live [16], seen_value [16], seen_order [16], legal_order [16], fault [16];
    logic [3:0] predicted [16], actual [16], pc [16];
    logic [2:0] age [16];
    logic [1:0] domain [16];
    logic pending;
    logic [3:0] restart_owner, restart_pc, failed_owner;
    logic [2:0] restart_age;
    logic [1:0] reason;
    logic equal_order_failure;
    int population, oldest;
    logic monotonically_younger, older_than_store;
    logic active, expected_value, expected_order, failing, expected_commit;
    logic expected_alloc, expected_store, expected_train;
    logic [3:0] failure_owner;
    logic [1:0] failure_reason;
    logic canceled_seen = 0;
    logic [3:0] canceled_owner = 0;
    logic previously_held = 0;
    logic [5:0] goals;

    always_comb begin
        population = 0;
        oldest = -1;
        monotonically_younger = 1;
        older_than_store = 0;
        for (int label = 0; label < 16; label++) begin
            if (live[label]) begin
                population++;
                if (oldest < 0) oldest = label;
                else if (age[label] < age[oldest]) oldest = label;
                if (age[label] >= alloc_age_i) monotonically_younger = 0;
                if (age[label] <= store_age_i) older_than_store = 1;
            end
        end
        active = rst_n && !flush_i && !pending;
        expected_value = active && value_valid_i && live[value_owner_i] &&
            !seen_value[value_owner_i];
        expected_order = active && order_valid_i && live[order_owner_i] &&
            (!seen_order[order_owner_i] || (legal_order[order_owner_i] && !order_ok_i));
        failing = 0;
        failure_owner = 0;
        failure_reason = 0;
        if (expected_value && (value_fault_i || value_data_i != predicted[value_owner_i])) begin
            failing = 1;
            failure_owner = value_owner_i;
            failure_reason = value_fault_i ? 3 : 1;
        end
        if (expected_order && !order_ok_i) begin
            if (!failing || age[order_owner_i] < age[failure_owner] ||
                (age[order_owner_i] == age[failure_owner] && failure_reason == 1)) begin
                failure_owner = order_owner_i;
                failure_reason = 2;
            end
            failing = 1;
        end
        expected_alloc = active && !failing && population < 2 &&
            !live[alloc_owner] && monotonically_younger;
        expected_commit = active && !failing && live[commit_owner_i] &&
            int'(commit_owner_i) == oldest && seen_value[commit_owner_i] &&
            !fault[commit_owner_i] && actual[commit_owner_i] == predicted[commit_owner_i] &&
            seen_order[commit_owner_i] && legal_order[commit_owner_i];
        expected_store = active && !failing && !older_than_store &&
            !(alloc_valid && expected_alloc && alloc_age_i <= store_age_i);
        expected_train = commit_valid_i && expected_commit;

        goals[0] = train_valid;
        goals[1] = replay_valid && replay_reason == 2 && equal_order_failure;
        goals[2] = previously_held && replay_valid && !replay_ready_i;
        goals[3] = canceled_seen && population != 0 && value_valid_i &&
            value_owner_i == canceled_owner && value_rejected;
        goals[4] = alloc_valid && alloc_ready && alloc_age_i <= store_age_i && !store_allow;
        goals[5] = expected_order && !order_ok_i && commit_valid_i &&
            order_owner_i == commit_owner_i && seen_value[commit_owner_i] &&
            !fault[commit_owner_i] && actual[commit_owner_i] == predicted[commit_owner_i] &&
            seen_order[commit_owner_i] && legal_order[commit_owner_i] && !commit_ready && !train_valid;
    end

    always_ff @(posedge clk) begin
        previously_held <= rst_n && !flush_i && replay_valid && !replay_ready_i;
        // Fresh abstract labels implement the caller's nonreuse premise.  They
        // never reset or wrap during this bounded experiment; reaching16 stops
        // allocation.  The production tracker itself receives no such counter.
        if (alloc_valid && expected_alloc) next_owner <= next_owner + 1'b1;

        if (cycle != 0 && (!rst_n || flush_i || (pending && replay_ready_i)) && population != 0) begin
            canceled_seen <= 1;
            canceled_owner <= 4'(oldest);
        end

        if (!rst_n || flush_i || (pending && replay_ready_i)) begin
            pending <= 0;
            restart_owner <= 0;
            restart_age <= 0;
            restart_pc <= 0;
            failed_owner <= 0;
            reason <= 0;
            equal_order_failure <= 0;
            for (int label = 0; label < 16; label++) begin
                live[label] <= 0;
                seen_value[label] <= 0;
                seen_order[label] <= 0;
                legal_order[label] <= 0;
                fault[label] <= 0;
                predicted[label] <= 0;
                actual[label] <= 0;
                pc[label] <= 0;
                age[label] <= 0;
                domain[label] <= 0;
            end
        end else if (!pending) begin
            if (expected_value) begin
                seen_value[value_owner_i] <= 1;
                actual[value_owner_i] <= value_data_i;
                fault[value_owner_i] <= value_fault_i;
            end
            if (expected_order) begin
                seen_order[order_owner_i] <= 1;
                legal_order[order_owner_i] <= order_ok_i;
            end
            if (expected_train) live[commit_owner_i] <= 0;
            if (alloc_valid && expected_alloc) begin
                live[alloc_owner] <= 1;
                predicted[alloc_owner] <= alloc_prediction_i;
                pc[alloc_owner] <= alloc_pc_i;
                age[alloc_owner] <= alloc_age_i;
                domain[alloc_owner] <= alloc_domain_i;
                seen_value[alloc_owner] <= 0;
                seen_order[alloc_owner] <= 0;
                legal_order[alloc_owner] <= 0;
                fault[alloc_owner] <= 0;
                actual[alloc_owner] <= 0;
            end
            if (failing) begin
                pending <= 1;
                restart_owner <= 4'(oldest);
                restart_age <= age[oldest];
                restart_pc <= pc[oldest];
                failed_owner <= failure_owner;
                reason <= failure_reason;
                equal_order_failure <= failure_reason == 2 &&
                    ((seen_value[failure_owner] && !fault[failure_owner] &&
                      actual[failure_owner] == predicted[failure_owner]) ||
                     (expected_value && value_owner_i == failure_owner &&
                      !value_fault_i && value_data_i == predicted[failure_owner]));
            end
        end

        if (rst_n) begin
            formal_population: assert(int'(live_count) == population && population <= 2);
            formal_acceptance: assert(alloc_ready == expected_alloc &&
                value_ready == active && order_ready == active &&
                value_accepted == expected_value && order_accepted == expected_order &&
                value_rejected == (active && value_valid_i && !expected_value) &&
                order_rejected == (active && order_valid_i && !expected_order));
            formal_visibility: assert(commit_ready == expected_commit && store_allow == expected_store);
            formal_training: assert(train_valid == expected_train &&
                train_owner == (expected_train ? commit_owner_i : 4'b0) &&
                train_pc == (expected_train ? pc[commit_owner_i] : 4'b0) &&
                train_domain == (expected_train ? domain[commit_owner_i] : 2'b0) &&
                train_value == (expected_train ? actual[commit_owner_i] : 4'b0));
            formal_recovery: assert(replay_valid == (pending && !flush_i) &&
                (!replay_valid || {replay_restart_owner, replay_restart_age, replay_restart_pc,
                                  replay_failed_owner, replay_reason} ==
                                 {restart_owner, restart_age, restart_pc, failed_owner, reason}));
            if (cycle > 1 && $past(rst_n && !flush_i && replay_valid && !replay_ready_i) && !flush_i)
                formal_held_replay: assert(replay_valid &&
                    {replay_restart_owner, replay_restart_age, replay_restart_pc,
                     replay_failed_owner, replay_reason} ==
                    $past({replay_restart_owner, replay_restart_age, replay_restart_pc,
                           replay_failed_owner, replay_reason}));

            formal_seen <= formal_seen | goals;
            cover_commit: cover(goals[0]);
            cover_equal_order_replay: cover(goals[1]);
            cover_held_replay: cover(goals[2]);
            cover_stale_after_cancel: cover(goals[3]);
            cover_allocation_store_barrier: cover(goals[4]);
            cover_revocation_commit_collision: cover(goals[5]);
        end
    end
endmodule
