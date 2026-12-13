`default_nettype none

// CPU15 wave-one last-value predictor.  The caller supplies committed,
// value-validated and order-validated observations; speculative execution alone
// is never a training event.  Full PC/domain tags qualify every lookup.
module cpu15_value_predictor #(
    parameter int unsigned ENTRIES   = 16,
    parameter int unsigned CONF_BITS = 2,
    parameter int unsigned THRESHOLD = 2,
    parameter int unsigned XLEN      = 64,
    parameter int unsigned PC_W      = 64,
    parameter int unsigned DOMAIN_W  = 16
) (
    input  logic                   clk,
    input  logic                   rst_n,
    input  logic                   enable_i,

    input  logic                   lookup_valid_i,
    input  logic [PC_W-1:0]        lookup_pc_i,
    input  logic [DOMAIN_W-1:0]    lookup_domain_i,
    output logic                   lookup_hit_o,
    output logic                   predict_valid_o,
    output logic [XLEN-1:0]        predict_value_o,
    output logic [CONF_BITS-1:0]   confidence_o,

    input  logic                   train_valid_i,
    input  logic                   train_committed_i,
    input  logic                   train_value_valid_i,
    input  logic                   train_order_valid_i,
    input  logic                   train_squashed_i,
    input  logic [PC_W-1:0]        train_pc_i,
    input  logic [DOMAIN_W-1:0]    train_domain_i,
    input  logic [XLEN-1:0]        train_value_i,
    output logic                   train_accepted_o,

    input  logic                   flush_all_i,
    input  logic                   flush_domain_valid_i,
    input  logic [DOMAIN_W-1:0]    flush_domain_i
);
    localparam int unsigned INDEX_BITS = (ENTRIES > 1) ? $clog2(ENTRIES) : 1;
    localparam logic [CONF_BITS-1:0] CONF_MAX = {CONF_BITS{1'b1}};
    localparam logic [CONF_BITS-1:0] PRED_THRESHOLD = CONF_BITS'(THRESHOLD);

    logic                     valid_q      [0:ENTRIES-1];
    logic [PC_W-1:0]          pc_q         [0:ENTRIES-1];
    logic [DOMAIN_W-1:0]      domain_q     [0:ENTRIES-1];
    logic [XLEN-1:0]          value_q      [0:ENTRIES-1];
    logic [CONF_BITS-1:0]     confidence_q [0:ENTRIES-1];
    logic [INDEX_BITS-1:0]    lookup_index;
    logic [INDEX_BITS-1:0]    train_index;

    // Every input bit participates in the placement hash.  The hash is only a
    // placement choice: equality of the complete tags is still required.
    function automatic logic [INDEX_BITS-1:0] index_for(
        input logic [PC_W-1:0]     pc,
        input logic [DOMAIN_W-1:0] domain
    );
        logic [INDEX_BITS-1:0] folded;
        folded = '0;
        for (int unsigned bit_number = 0; bit_number < PC_W; bit_number++)
            folded[bit_number % INDEX_BITS] =
                folded[bit_number % INDEX_BITS] ^ pc[bit_number];
        for (int unsigned bit_number = 0; bit_number < DOMAIN_W; bit_number++)
            folded[bit_number % INDEX_BITS] =
                folded[bit_number % INDEX_BITS] ^ domain[bit_number];
        if (ENTRIES == 1)
            folded = '0;
        return folded;
    endfunction

    always_comb begin
        lookup_index = index_for(lookup_pc_i, lookup_domain_i);
        train_index = index_for(train_pc_i, train_domain_i);

        // The squash term is the exact mutation point used by the independent
        // negative campaign.  Removing it must cause a scoreboard failure.
        train_accepted_o = rst_n && enable_i && train_valid_i &&
            train_committed_i && train_value_valid_i && train_order_valid_i &&
            !train_squashed_i && !flush_all_i &&
            !(flush_domain_valid_i && (flush_domain_i == train_domain_i));

        lookup_hit_o = 1'b0;
        predict_valid_o = 1'b0;
        predict_value_o = '0;
        confidence_o = '0;
        if (rst_n && enable_i && lookup_valid_i && !flush_all_i &&
            !(flush_domain_valid_i && (flush_domain_i == lookup_domain_i)) &&
            valid_q[lookup_index] &&
            (pc_q[lookup_index] == lookup_pc_i) &&
            (domain_q[lookup_index] == lookup_domain_i)) begin
            lookup_hit_o = 1'b1;
            confidence_o = confidence_q[lookup_index];
            if (confidence_q[lookup_index] >= PRED_THRESHOLD) begin
                predict_valid_o = 1'b1;
                predict_value_o = value_q[lookup_index];
            end
        end
    end

    // Reset is synchronous and active low; output qualification also suppresses
    // observations combinationally while reset is asserted.  A reset request
    // must span a rising edge to clear the retained state.
    always_ff @(posedge clk) begin
        if (!rst_n || flush_all_i) begin
            for (int unsigned entry = 0; entry < ENTRIES; entry++) begin
                valid_q[entry] <= 1'b0;
                pc_q[entry] <= '0;
                domain_q[entry] <= '0;
                value_q[entry] <= '0;
                confidence_q[entry] <= '0;
            end
        end else begin
            for (int unsigned entry = 0; entry < ENTRIES; entry++) begin
                // A different domain may install at a slot being invalidated.
                // Training for the flushed domain was suppressed above.
                if (train_accepted_o && (train_index == INDEX_BITS'(entry))) begin
                    valid_q[entry] <= 1'b1;
                    pc_q[entry] <= train_pc_i;
                    domain_q[entry] <= train_domain_i;
                    value_q[entry] <= train_value_i;
                    if (valid_q[entry] && (pc_q[entry] == train_pc_i) &&
                        (domain_q[entry] == train_domain_i) &&
                        (value_q[entry] == train_value_i)) begin
                        confidence_q[entry] <= (confidence_q[entry] == CONF_MAX) ?
                            CONF_MAX : confidence_q[entry] + CONF_BITS'(1);
                    end else begin
                        confidence_q[entry] <= '0;
                    end
                end else if (flush_domain_valid_i && valid_q[entry] &&
                             (domain_q[entry] == flush_domain_i)) begin
                    valid_q[entry] <= 1'b0;
                    pc_q[entry] <= '0;
                    domain_q[entry] <= '0;
                    value_q[entry] <= '0;
                    confidence_q[entry] <= '0;
                end
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if ((ENTRIES == 0) || ((ENTRIES & (ENTRIES - 1)) != 0))
            $fatal(1, "CPU15_PREDICTOR_PARAMETER ENTRIES must be a positive power of two");
        if ((CONF_BITS == 0) || (CONF_BITS > 16))
            $fatal(1, "CPU15_PREDICTOR_PARAMETER CONF_BITS must be in [1,16]");
        if ((THRESHOLD == 0) || (THRESHOLD >= (32'd1 << CONF_BITS)))
            $fatal(1, "CPU15_PREDICTOR_PARAMETER THRESHOLD must be in [1,2**CONF_BITS-1]");
        if ((XLEN == 0) || (PC_W == 0) || (DOMAIN_W == 0))
            $fatal(1, "CPU15_PREDICTOR_PARAMETER data and tag widths must be positive");
    end
`endif
endmodule

`default_nettype wire
