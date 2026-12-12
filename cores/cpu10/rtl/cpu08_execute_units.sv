`timescale 1ns/1ps
module cpu08_execute_units(
  input logic clk_i,rst_ni,
  input cpu08_pkg::issue_t issue_i[cpu08_pkg::FU_COUNT],
  output logic [cpu08_pkg::FU_COUNT-2:0] ready_o,
  output cpu08_pkg::result_t result_o[cpu08_pkg::FU_COUNT-1],
  input logic [cpu08_pkg::FU_COUNT-2:0] result_ready_i,
  output cpu08_pkg::issue_t owner_o[cpu08_pkg::FU_COUNT-1]
);
  import cpu08_pkg::*;
  result_t alu_q[2],fp_q;
  issue_t owner_q[FU_COUNT-1];
  for(genvar k=0;k<2;k++)begin: alu_lanes
    logic legal,simple,write_rd,control,taken;
    logic [63:0] value,next_pc,target;
    logic unused;
    rv64_execute alu(.insn_i(issue_i[k].uop.insn),.a_i(issue_i[k].operand[0]),.b_i(issue_i[k].operand[1]),
      .pc_i(issue_i[k].uop.pc),.length_i(issue_i[k].uop.length),.legal_o(legal),.simple_o(simple),
      .rd_write_o(write_rd),.control_o(control),.taken_o(taken),.result_o(value),.next_pc_o(next_pc),.target_o(target));
    assign unused=^{simple,write_rd,control,taken,target};
    assign ready_o[k]=!alu_q[k].valid;
    assign result_o[k]=alu_q[k];
    always_ff @(posedge clk_i)begin
      if(!rst_ni)begin alu_q[k]<='0;owner_q[k]<='0;end
      else begin
        if(alu_q[k].valid&&result_ready_i[k])alu_q[k].valid<=0;
        if(issue_i[k].valid&&ready_o[k])begin
          owner_q[k]<=issue_i[k];alu_q[k]<='0;alu_q[k].valid<=1;alu_q[k].token<=issue_i[k].token;
          alu_q[k].value<=value;alu_q[k].next_pc<=next_pc;
          if(!legal)begin alu_q[k].fault<=1;alu_q[k].cause<=2;alu_q[k].tval<={32'b0,issue_i[k].uop.raw};end
        end
      end
    end
`ifndef SYNTHESIS
    assert property(@(posedge clk_i) disable iff(!rst_ni) result_o[k].valid&&!result_ready_i[k] |=> result_o[k].valid&&$stable(result_o[k]));
`endif
  end
  cpu08_muldiv muldiv(.clk_i,.rst_ni,.issue_i(issue_i[FU_MDU]),.ready_o(ready_o[FU_MDU]),
    .result_o(result_o[FU_MDU]),.result_ready_i(result_ready_i[FU_MDU]));
  logic [63:0] fp_value;
  logic [4:0] fp_flags;
  logic fp_integer,fp_illegal;
  cpu05_fp_execute fp(.insn_i(issue_i[FU_FP].uop.insn),.a_i(issue_i[FU_FP].operand[0]),
    .b_i(issue_i[FU_FP].operand[1]),.c_i(issue_i[FU_FP].operand[2]),.int_i(issue_i[FU_FP].operand[0]),
    .frm_i(issue_i[FU_FP].uop.frm),.result_o(fp_value),.flags_o(fp_flags),.int_result_o(fp_integer),.illegal_o(fp_illegal));
  assign ready_o[FU_FP]=!fp_q.valid;
  assign result_o[FU_FP]=fp_q;
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin fp_q<='0;owner_q[FU_FP]<='0;owner_q[FU_MDU]<='0;end
    else begin
      if(issue_i[FU_MDU].valid&&ready_o[FU_MDU])owner_q[FU_MDU]<=issue_i[FU_MDU];
      if(fp_q.valid&&result_ready_i[FU_FP])fp_q.valid<=0;
      if(issue_i[FU_FP].valid&&ready_o[FU_FP])begin
        owner_q[FU_FP]<=issue_i[FU_FP];fp_q<='0;fp_q.valid<=1;fp_q.token<=issue_i[FU_FP].token;
        fp_q.value<=fp_value;fp_q.flags<=fp_flags;fp_q.next_pc<=issue_i[FU_FP].uop.pc+64'(issue_i[FU_FP].uop.length);
        if(fp_illegal||(fp_integer==issue_i[FU_FP].uop.destination_fp))begin
          fp_q.fault<=1;fp_q.cause<=2;fp_q.tval<={32'b0,issue_i[FU_FP].uop.raw};
        end
      end
    end
  end
  for(genvar k=0;k<FU_COUNT-1;k++)begin: owner_observations
    assign owner_o[k]=owner_q[k];
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i) disable iff(!rst_ni) result_o[FU_FP].valid&&!result_ready_i[FU_FP] |=> result_o[FU_FP].valid&&$stable(result_o[FU_FP]));
`endif
endmodule
