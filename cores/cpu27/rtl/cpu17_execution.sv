`timescale 1ns/1ps
// Optional observation outputs are intentionally unconnected.
/* verilator lint_off PINCONNECTEMPTY */
// One physical two-ALU/MDU/FP cluster. Each accepted instruction reserves
// a private return slot, so a stalled consumer cannot retain a shared FU.
// Serial instructions, including RVV, enter through the two private services.
module cpu17_execution (
  input logic clk_i,rst_ni,input logic [31:0] epoch_i,
  input cpu08_pkg::issue_t issue_i[2][cpu08_pkg::FU_COUNT],
  output logic [cpu17_pkg::PORTS-1:0] grant_o[2],
  input logic [1:0] serial_fire_i,
  input cpu08_pkg::result_t serial_i[2],output logic [1:0] serial_ready_o,
  output cpu08_pkg::result_t result_o[2][cpu08_pkg::FU_COUNT],
  input logic [cpu08_pkg::FU_COUNT-1:0] ready_i[2],
  output cpu17_pkg::owner_t owner_o[2][cpu08_pkg::FU_COUNT],
  output logic [cpu08_pkg::FU_COUNT-1:0] reserved_o[2]
);
  import cpu08_pkg::*;
  import cpu17_pkg::*;
  issue_t selected[FU_COUNT];
  logic [PORTS-1:0] available;
  result_t finished[PORTS];
  assign selected[FU_SERIAL]='0;
  cpu08_execute_units cluster(.clk_i,.rst_ni,.issue_i(selected),.ready_o(available),
    .result_o(finished),.result_ready_i('1),.owner_o());

  logic [FU_COUNT-1:0] accept_op[2],deposit[2];
  result_t incoming[2][FU_COUNT];
  for (genvar p=0;p<PORTS;p++) begin: shared_fu
    logic [1:0] eligible,grant;
    logic target_q;
    cpu17_rr #(.FIRST(bit'(p%2))) schedule(.clk_i,.rst_ni,.eligible_i(eligible),
      .available_i(available[p]),.grant_o(grant));
    assign selected[p]=grant[0] ? issue_i[0][p] : grant[1] ? issue_i[1][p] : '0;
    always_ff @(posedge clk_i)
      if (!rst_ni) target_q<=0;
      else if (|grant) target_q<=grant[1];
    for (genvar h=0;h<2;h++) begin: request
      assign eligible[h]=issue_i[h][p].valid && !reserved_o[h][p];
      assign grant_o[h][p]=grant[h];
      assign accept_op[h][p]=grant[h];
      assign deposit[h][p]=finished[p].valid && target_q==bit'(h);
      assign incoming[h][p]=finished[p];
    end
  end

  for (genvar h=0;h<2;h++) begin: hart
    assign accept_op[h][FU_SERIAL]=serial_fire_i[h];
    assign serial_ready_o[h]=reserved_o[h][FU_SERIAL] && !result_o[h][FU_SERIAL].valid;
    assign deposit[h][FU_SERIAL]=serial_i[h].valid && serial_ready_o[h];
    assign incoming[h][FU_SERIAL]=serial_i[h];
    for (genvar p=0;p<FU_COUNT;p++) begin: completion
      wire drain=result_o[h][p].valid && ready_i[h][p];
      always_ff @(posedge clk_i) begin
        if (!rst_ni) begin
          reserved_o[h][p]<=0;
          owner_o[h][p]<='0;
          result_o[h][p]<='0;
        end else begin
          if (accept_op[h][p]) begin
            reserved_o[h][p]<=1;
            owner_o[h][p]<=identify(bit'(h),epoch_i,issue_i[h][p]);
          end
          if (deposit[h][p]) result_o[h][p]<=incoming[h][p];
          if (drain) begin
            reserved_o[h][p]<=0;
            result_o[h][p].valid<=0;
          end
        end
      end
`ifndef SYNTHESIS
      // Count accepted operations independently of the allocation bitmap.
      int unsigned balance;
      always_ff @(posedge clk_i) begin
        if (!rst_ni) balance<=0;
        else begin
          assert(balance==int'(reserved_o[h][p]) && !(accept_op[h][p] && reserved_o[h][p]))
            else $fatal(1,"CPU17_CONSERVATION");
          balance<=balance+int'(accept_op[h][p])-int'(drain);
          if (deposit[h][p])
            assert(reserved_o[h][p] && !result_o[h][p].valid &&
                   owner_o[h][p].hart==bit'(h) && owner_o[h][p].epoch==epoch_i &&
                   owner_o[h][p].token==incoming[h][p].token)
              else $fatal(1,"CPU17_RESULT_IDENTITY");
        end
      end
      assert property(@(posedge clk_i) disable iff(!rst_ni)
        result_o[h][p].valid && !ready_i[h][p] |=>
        $stable(result_o[h][p]) && $stable(owner_o[h][p]));
`endif
    end
  end
endmodule
/* verilator lint_on PINCONNECTEMPTY */
