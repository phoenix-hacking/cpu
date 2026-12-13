`timescale 1ns/1ps
// In-order instruction supply for the research engine. The caller returns
// up to eight consecutive RV64 words at pc_o. A short accepted prefix
// advances the next fetch by exactly that many words. Resolve BEQ at commit.
module cpu27_fetch import cpu27_pkg::*; (
  input logic clk,rst_n,
  input logic [31:0] words_i[8],input logic [3:0] valid_i,
  output logic [63:0] pc_o,fault_pc_o,output logic stopped_o,
  output uop_t bundle_o[8],output logic [3:0] count_o,
  input logic [3:0] accepted_i,input id_t names_i[8],
  input retire_t commit_i[8],input logic trap_i,input id_t trap_id_i
);
  logic waiting;
  id_t barrier;
  logic [63:0] target;
  // PCs share the window slot lifetime. Reuse and fault cannot coincide
  // because a trapping cycle accepts no new names.
  logic [63:0] pcs[256];
  function automatic uop_t decode(input logic [31:0] insn);
    uop_t u;
    u='0;u.op=ILLEGAL;u.rd=insn[11:7];u.rs[0]=insn[19:15];
    case(insn[6:0])
      7'h13,7'h03:begin
        u.imm={{52{insn[31]}},insn[31:20]};
        if(insn[6:0]==7'h13 && insn[14:12]==0) u.op=ADDI;
        if(insn[6:0]==7'h03 && insn[14:12]==3) u.op=LD;
      end
      7'h33:begin
        u.rs[1]=insn[24:20];
        case({insn[31:25],insn[14:12]})
          10'h000:u.op=ADD;
          10'h100:u.op=SUB;
          10'h004:u.op=XOR64;
          10'h008:u.op=MUL;
          default:u.op=ILLEGAL;
        endcase
      end
      7'h63:if(insn[14:12]==0) begin
        u.op=BEQ;u.rd=0;u.rs[1]=insn[24:20];
        u.imm={{51{insn[31]}},insn[31],insn[7],insn[30:25],insn[11:8],1'b0};
      end
      default: ;
    endcase
    if(u.op==ILLEGAL) begin u.rd=0;u.rs='0;end
    return u;
  endfunction
  always_comb begin
    logic stop;
    stop=waiting || stopped_o;
    count_o=0;
    for(int l=0;l<8;l++) begin
      bundle_o[l]=decode(words_i[l]);
      if(!stop && l<int'(valid_i)) begin
        count_o++;
        if(bundle_o[l].op inside {BEQ,ILLEGAL}) stop=1;
      end
    end
  end
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      pc_o<=0;waiting<=0;stopped_o<=0;barrier<='0;target<=0;fault_pc_o<=0;
    end else if(trap_i) begin
      stopped_o<=1;fault_pc_o<=pcs[trap_id_i.slot[7:0]];waiting<=0;
    end else begin
      pc_o<=pc_o+4*64'(accepted_i);
      for(int l=0;l<8;l++) begin
        if(l<int'(accepted_i)) begin
          pcs[names_i[l].slot[7:0]]<=pc_o+4*64'(l);
          if(bundle_o[l].op==BEQ) begin
            waiting<=1;barrier<=names_i[l];target<=pc_o+4*64'(l)+bundle_o[l].imm;
          end
        end
        if(waiting && commit_i[l].valid && commit_i[l].id==barrier) begin
          waiting<=0;
          if(commit_i[l].data[0]) pc_o<=target;
        end
      end
    end
  end
endmodule
