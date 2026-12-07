`timescale 1ns/1ps
// Actual matcher and execution RTL, independent raw-field arithmetic, and an
// independent two-obligation response ledger. Inputs are unconstrained each
// cycle; only eligible canonical decoded pairs may enter the execution port.
module cpu13_formal_fusion #(
  parameter int COMPRESSED_FIRST=0,
  parameter int COMPRESSED_SECOND=0
)(
  input logic clk,send,first_ready,second_ready,enabled,single_step,
  input logic[19:0] upper,
  input logic[11:0] lower,
  input logic[4:0] destination,
  input logic[3:0] reject_kind,
  output logic[5:0] formal_seen=0
);
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu13_fusion_pkg::*;
  logic[5:0] cycle=0;
  wire rst_n=cycle!=0;
  always_ff @(posedge clk)if(cycle<63)cycle<=cycle+1;
  logic[31:0] raw_first,raw_second;
  logic[63:0] second_pc;
  csr_state_t csr;
  uop_t decoded_first,decoded_second,first_uop,second_uop;
  logic eligible,expected_eligible,legal_originals;
  fusion_request_t request,owner,expected_owner;
  result_t results[2],expected_results[2];
  logic ready;
  logic[63:0] operations,expected_operations=0,next_token=1,accepted_members=0;
  logic[1:0] owed=0;
  logic signed[63:0] upper_value,lower_value;
  logic[5:0] formal_cover;
  always_comb begin
    csr='0;csr.privilege=PRIV_M;
    raw_first={upper,destination,7'h37};raw_second={lower,destination,3'b000,destination,7'h13};
    if(COMPRESSED_FIRST!=0)raw_first={16'b0,3'b011,upper[5],destination,upper[4:0],2'b01};
    if(COMPRESSED_SECOND!=0)raw_second={16'b0,3'b000,lower[5],destination,lower[4:0],2'b01};
    second_pc=64'h1000+(COMPRESSED_FIRST!=0?64'd2:64'd4);
    first_uop=decoded_first;second_uop=decoded_second;
    case(reject_kind)
      1:second_uop.insn[6:0]=7'h1b; // ADDIW is a different RV64 operation.
      2:second_uop.destination=destination^5'b1;
      3:second_uop.source_reg[0]=destination^5'b1;
      4:second_uop.pc=second_pc+2;
      5:second_uop.privilege=PRIV_U;
      6:first_uop.fault=1;
      7:second_uop.fault=1;
      8:first_uop.serializing=1;
      9:second_uop.serializing=1;
      10:first_uop.predicted_pc=second_pc+2;
      11:second_uop.predicted_pc=second_uop.pc;
      12:first_uop.kind=OP_CONTROL;
      13:second_uop.source_fp=3'b001;
      14:first_uop.destination_valid=0;
      15:second_uop.interrupt_taken=1;
      default:;
    endcase
    legal_originals=destination!=0;
    if(COMPRESSED_FIRST!=0)legal_originals&=destination!=2&&upper[5:0]!=0;
    expected_eligible=legal_originals&&reject_kind==0&&enabled&&!single_step;
    request='0;request.valid=rst_n&&send&&eligible;
    request.first_token=next_token;request.second_token=next_token+1;
    request.first_uop=first_uop;request.second_uop=second_uop;
    // Sign extension precedes the shift/add in the independent reference.
    upper_value=COMPRESSED_FIRST!=0?64'($signed({raw_first[12],raw_first[6:2]})):
      64'($signed(raw_first[31:12]));
    upper_value=upper_value<<<12;
    lower_value=COMPRESSED_SECOND!=0?64'($signed({raw_second[12],raw_second[6:2]})):
      64'($signed(raw_second[31:20]));
    formal_cover[0]=request.valid&&ready;
    formal_cover[1]=rst_n&&send&&legal_originals&&reject_kind!=0&&!eligible;
    formal_cover[2]=results[0].valid&&results[1].valid&&!first_ready&&!second_ready;
    formal_cover[3]=owed==2'b11&&second_ready&&!first_ready;
    formal_cover[4]=owed==2'b11&&first_ready&&!second_ready;
    formal_cover[5]=expected_operations>=2&&accepted_members>=4&&owed==0;
  end
  cpu08_decode decode_first(.raw_i(raw_first),.pc_i(64'h1000),.csr_i(csr),.uop_o(decoded_first));
  cpu08_decode decode_second(.raw_i(raw_second),.pc_i(second_pc),.csr_i(csr),.uop_o(decoded_second));
  cpu13_fusion_match matcher(.first_i(first_uop),.second_i(second_uop),.enable_i(enabled),.single_step_i(single_step),.eligible_o(eligible));
  cpu13_fused_execute dut(.clk_i(clk),.rst_ni(rst_n),.request_i(request),.ready_o(ready),
    .result_o(results),.result_ready_i({second_ready,first_ready}),.accepted_operations_o(operations),.owner_o(owner));
  always_ff @(posedge clk)begin
    if(!rst_n)begin
      expected_operations<=0;next_token<=1;accepted_members<=0;owed<=0;
      expected_owner<='0;expected_results[0]<='0;expected_results[1]<='0;
    end else begin
      assert(eligible==expected_eligible);
      assert(ready==(owed==0));assert(operations==expected_operations);
      assert(owner==expected_owner);
      for(int k=0;k<2;k++)begin
        assert(results[k].valid==owed[k]);
        if(owed[k])assert(results[k]==expected_results[k]);
      end
      if(owed[0]&&first_ready)owed[0]<=0;
      if(owed[1]&&second_ready)owed[1]<=0;
      accepted_members<=accepted_members+64'(owed[0]&&first_ready)+64'(owed[1]&&second_ready);
      if(request.valid&&ready)begin
        assert(owed==0);assert(legal_originals&&reject_kind==0);
        expected_owner<=request;expected_operations<=expected_operations+1;next_token<=next_token+2;owed<=2'b11;
        expected_results[0]<='0;expected_results[0].valid<=1;expected_results[0].token<=next_token;
        expected_results[0].value<=64'(upper_value);expected_results[0].next_pc<=second_pc;
        expected_results[1]<='0;expected_results[1].valid<=1;expected_results[1].token<=next_token+1;
        expected_results[1].value<=64'(upper_value+lower_value);
        expected_results[1].next_pc<=second_pc+(COMPRESSED_SECOND!=0?64'd2:64'd4);
      end
      assert(accepted_members+64'(owed[0])+64'(owed[1])==expected_operations*2);
      formal_seen<=formal_seen|formal_cover;
      cover(formal_cover[0]);cover(formal_cover[1]);cover(formal_cover[2]);
      cover(formal_cover[3]);cover(formal_cover[4]);cover(formal_cover[5]);
    end
  end
endmodule
