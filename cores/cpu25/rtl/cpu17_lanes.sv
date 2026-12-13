`timescale 1ns/1ps
// A single compute pipeline, two independently schedulable load-write ports.
// Compute conservatively reserves both banks. Loads to different banks may pair.
module cpu17_lanes #(parameter int LANES=2)(
  input logic clk_i,rst_ni,input cpu17_pkg::beat_t beat_i[2],
  output logic [1:0] grant_o,output cpu17_pkg::beat_result_t result_o,
  output logic lane_conflict_o,bank_conflict_o
);
  import cpu17_pkg::*;
  logic [1:0] requests,winner;
  beat_t selected;
  for (genvar h=0;h<2;h++) begin: contenders
    assign requests[h]=beat_i[h].math || |beat_i[h].load_banks;
  end
  assign lane_conflict_o=beat_i[0].math && beat_i[1].math;
  assign bank_conflict_o=|(beat_i[0].load_banks & beat_i[1].load_banks);
  cpu17_rr arbiter(.clk_i,.rst_ni,.available_i(1'b1),.eligible_i(requests),.grant_o(winner));
  assign grant_o=rst_ni && !beat_i[0].math && !beat_i[1].math && !bank_conflict_o ?
    requests : winner;
  assign selected=grant_o[1] ? beat_i[1] : beat_i[0];
  for (genvar p=0;p<4;p++) begin: lanes
    if (p<LANES) begin: active
      cpu16_lane alu(.op_i(selected.op),.left_i(selected.lhs[p]),.right_i(selected.rhs[p]),
        .result_o(result_o.value[p]));
    end else begin: unused
      assign result_o.value[p]='0;
    end
  end
  cpu16_fp_lane fp(.fn_i(selected.fp_fn),.double_i(selected.dbl),.scalar_i(selected.scalar),
    .frm_i(selected.frm),.vs2_i(selected.lhs[0]),.vs1_i(selected.fs1),.vd_i(selected.old_vd),
    .data_o(result_o.fp_value),.flags_o(result_o.flags));
`ifndef SYNTHESIS
  assert property(@(posedge clk_i) disable iff(!rst_ni)
    &grant_o |-> !beat_i[0].math && !beat_i[1].math && !bank_conflict_o);
`endif
endmodule
