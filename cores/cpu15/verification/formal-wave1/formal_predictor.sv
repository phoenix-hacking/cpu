// Reduced public-interface ghost model for the production last-value table.
module cpu15_formal_predictor (
    input logic clk,
    input logic reset_request_i,
    input logic enable_i,
    input logic lookup_valid_i,
    input logic [3:0] lookup_pc_i,
    input logic [1:0] lookup_domain_i,
    input logic train_valid_i,
    input logic train_committed_i,
    input logic train_value_valid_i,
    input logic train_order_valid_i,
    input logic train_squashed_i,
    input logic [3:0] train_pc_i,
    input logic [1:0] train_domain_i,
    input logic [3:0] train_value_i,
    input logic flush_all_i,
    input logic flush_domain_valid_i,
    input logic [1:0] flush_domain_i,
    output logic [5:0] formal_seen = 0
);
    logic [4:0] cycle = 0;
    wire rst_n = (cycle != 0) && !reset_request_i;
    always_ff @(posedge clk)
        if (cycle != 31) cycle <= cycle + 1'b1;

    logic lookup_hit, prediction_valid, training_accepted;
    logic [3:0] prediction;
    logic [1:0] confidence;
    cpu15_value_predictor #(.ENTRIES(2), .CONF_BITS(2), .THRESHOLD(2),
        .XLEN(4), .PC_W(4), .DOMAIN_W(2)) dut (
        .clk(clk), .rst_n(rst_n), .enable_i(enable_i),
        .lookup_valid_i(lookup_valid_i), .lookup_pc_i(lookup_pc_i),
        .lookup_domain_i(lookup_domain_i), .lookup_hit_o(lookup_hit),
        .predict_valid_o(prediction_valid), .predict_value_o(prediction),
        .confidence_o(confidence), .train_valid_i(train_valid_i),
        .train_committed_i(train_committed_i),
        .train_value_valid_i(train_value_valid_i),
        .train_order_valid_i(train_order_valid_i),
        .train_squashed_i(train_squashed_i), .train_pc_i(train_pc_i),
        .train_domain_i(train_domain_i), .train_value_i(train_value_i),
        .train_accepted_o(training_accepted), .flush_all_i(flush_all_i),
        .flush_domain_valid_i(flush_domain_valid_i),
        .flush_domain_i(flush_domain_i)
    );

    // A two-entry placement hash is exactly parity over the complete tags.
    // This model does not call the DUT's folding helper or inspect its arrays.
    wire lookup_slot = (^lookup_pc_i) ^ (^lookup_domain_i);
    wire training_slot = (^train_pc_i) ^ (^train_domain_i);
    logic reference_valid [2];
    logic [3:0] reference_pc [2];
    logic [1:0] reference_domain [2];
    logic [3:0] reference_value [2];
    logic [1:0] reference_confidence [2];
    wire permitted_training = rst_n && enable_i && train_valid_i &&
        train_committed_i && train_value_valid_i && train_order_valid_i &&
        !train_squashed_i && !flush_all_i &&
        !(flush_domain_valid_i && flush_domain_i == train_domain_i);
    wire matching_lookup = reference_valid[lookup_slot] &&
        reference_pc[lookup_slot] == lookup_pc_i &&
        reference_domain[lookup_slot] == lookup_domain_i;
    wire expected_hit = rst_n && enable_i && lookup_valid_i && !flush_all_i &&
        !(flush_domain_valid_i && flush_domain_i == lookup_domain_i) && matching_lookup;
    wire expected_prediction_valid = expected_hit &&
        reference_confidence[lookup_slot] >= 2;
    wire [1:0] expected_confidence = expected_hit ? reference_confidence[lookup_slot] : 2'b0;
    wire [3:0] expected_value = expected_prediction_valid ? reference_value[lookup_slot] : 4'b0;

    logic blocked_previous = 0;
    logic [3:0] blocked_pc = 0;
    logic [1:0] blocked_domain = 0;
    logic [3:0] blocked_value = 0;
    logic [1:0] blocked_confidence = 0;
    logic [5:0] goals;
    always_comb begin
        goals[0] = prediction_valid && confidence == 2;
        goals[1] = prediction_valid && confidence == 3;
        goals[2] = blocked_previous && lookup_pc_i == blocked_pc &&
            lookup_domain_i == blocked_domain && prediction_valid &&
            prediction == blocked_value && confidence == blocked_confidence;
        goals[3] = lookup_valid_i && matching_lookup &&
            reference_confidence[lookup_slot] >= 2 && !enable_i &&
            !lookup_hit && !prediction_valid;
        goals[4] = lookup_valid_i && matching_lookup && enable_i &&
            reference_confidence[lookup_slot] >= 2 && flush_domain_valid_i &&
            flush_domain_i == lookup_domain_i && !lookup_hit && !prediction_valid;
        goals[5] = training_accepted && flush_domain_valid_i &&
            train_domain_i != flush_domain_i && reference_valid[training_slot] &&
            reference_domain[training_slot] == flush_domain_i;
    end

    always_ff @(posedge clk) begin
        if (!rst_n || flush_all_i) begin
            for (int i = 0; i < 2; i++) begin
                reference_valid[i] <= 0;
                reference_pc[i] <= 0;
                reference_domain[i] <= 0;
                reference_value[i] <= 0;
                reference_confidence[i] <= 0;
            end
        end else begin
            for (int i = 0; i < 2; i++) begin
                if (permitted_training && int'(training_slot) == i) begin
                    reference_valid[i] <= 1;
                    reference_pc[i] <= train_pc_i;
                    reference_domain[i] <= train_domain_i;
                    reference_value[i] <= train_value_i;
                    if (reference_valid[i] && reference_pc[i] == train_pc_i &&
                        reference_domain[i] == train_domain_i &&
                        reference_value[i] == train_value_i) begin
                        if (reference_confidence[i] < 3)
                            reference_confidence[i] <= reference_confidence[i] + 1'b1;
                    end else reference_confidence[i] <= 0;
                end else if (flush_domain_valid_i && reference_valid[i] &&
                             reference_domain[i] == flush_domain_i) begin
                    reference_valid[i] <= 0;
                    reference_pc[i] <= 0;
                    reference_domain[i] <= 0;
                    reference_value[i] <= 0;
                    reference_confidence[i] <= 0;
                end
            end
        end

        if (!rst_n) blocked_previous <= 0;
        else begin
            blocked_previous <= enable_i && train_valid_i && train_committed_i &&
                train_value_valid_i && train_order_valid_i && train_squashed_i &&
                !flush_all_i && !(flush_domain_valid_i && flush_domain_i == train_domain_i) &&
                reference_valid[training_slot] && reference_pc[training_slot] == train_pc_i &&
                reference_domain[training_slot] == train_domain_i &&
                reference_confidence[training_slot] >= 2 &&
                reference_value[training_slot] != train_value_i;
            blocked_pc <= train_pc_i;
            blocked_domain <= train_domain_i;
            blocked_value <= reference_value[training_slot];
            blocked_confidence <= reference_confidence[training_slot];
        end

        if (cycle != 0) begin
            formal_lookup_hit: assert(lookup_hit == expected_hit);
            formal_prediction_valid: assert(prediction_valid == expected_prediction_valid);
            formal_prediction_value: assert(prediction == expected_value);
            formal_confidence: assert(confidence == expected_confidence);
        end
        if (rst_n) begin
            formal_seen <= formal_seen | goals;
            cover_prediction: cover(goals[0]);
            cover_saturation: cover(goals[1]);
            cover_squash_retained: cover(goals[2]);
            cover_disabled_trained: cover(goals[3]);
            cover_domain_flush: cover(goals[4]);
            cover_other_domain_training: cover(goals[5]);
        end
    end
endmodule
