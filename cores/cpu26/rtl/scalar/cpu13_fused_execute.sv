`timescale 1ns/1ps
// One accepted execution operation, two independently owned architectural
// completions. The LUI value is a sign-extended immediate; only one addition
// is needed for the dependent ADDI. Neither original boundary is discarded.
module cpu13_fused_execute(
  input logic clk_i,rst_ni,
  input cpu13_fusion_pkg::fusion_request_t request_i,
  output logic ready_o,
  output cpu08_pkg::result_t result_o[2],
  input logic[1:0] result_ready_i,
  output logic[63:0] accepted_operations_o,
  output cpu13_fusion_pkg::fusion_request_t owner_o
);
  import cpu08_pkg::*;
  import cpu13_fusion_pkg::*;
  result_t results_q[2];
  fusion_request_t owner_q;
  logic[63:0] operations_q;
  logic[63:0] first_value,second_value;
  assign first_value={{32{request_i.first_uop.insn[31]}},request_i.first_uop.insn[31:12],12'b0};
  assign second_value=first_value+{{52{request_i.second_uop.insn[31]}},request_i.second_uop.insn[31:20]};
  assign ready_o=!results_q[0].valid&&!results_q[1].valid;
  assign accepted_operations_o=operations_q;
  assign owner_o=owner_q;
  for(genvar k=0;k<2;k++)begin: completion_observation
    assign result_o[k]=results_q[k];
`ifndef SYNTHESIS
    assert property(@(posedge clk_i) disable iff(!rst_ni)
      result_o[k].valid&&!result_ready_i[k] |=> result_o[k].valid&&$stable(result_o[k]))
      else $fatal(1,"CPU13_FUSED_HELD_RESULT");
`endif
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      results_q[0]<='0;results_q[1]<='0;owner_q<='0;operations_q<=0;
    end else begin
      for(int k=0;k<2;k++)if(results_q[k].valid&&result_ready_i[k])results_q[k].valid<=0;
      if(request_i.valid&&ready_o)begin
`ifndef SYNTHESIS
        assert(lui_addi_pair(request_i.first_uop,request_i.second_uop))
          else $fatal(1,"CPU13_FUSED_INELIGIBLE_REQUEST");
        assert(request_i.first_token!=0&&request_i.second_token==request_i.first_token+1)
          else $fatal(1,"CPU13_FUSED_OWNER_ORDER");
`endif
        owner_q<=request_i;operations_q<=operations_q+1;
        results_q[0]<='0;results_q[0].valid<=1;results_q[0].token<=request_i.first_token;
        results_q[0].value<=first_value;
        results_q[0].next_pc<=request_i.first_uop.pc+64'(request_i.first_uop.length);
        results_q[1]<='0;results_q[1].valid<=1;results_q[1].token<=request_i.second_token;
        results_q[1].value<=second_value;
        results_q[1].next_pc<=request_i.second_uop.pc+64'(request_i.second_uop.length);
      end
    end
  end
endmodule
