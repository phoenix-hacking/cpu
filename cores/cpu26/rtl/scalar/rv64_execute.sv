`timescale 1ns/1ps
// Integer result datapath. Division is a combinational educational operator;
// synthesis timing/area are deliberately not claimed by this implementation.
module rv64_execute(
  input logic [31:0] insn_i,
  input logic [63:0] a_i,b_i,pc_i,
  input logic [2:0] length_i,
  output logic legal_o, simple_o, rd_write_o, control_o, taken_o,
  output logic [63:0] result_o,next_pc_o,target_o
);
  import cpu05_pkg::*;
  logic [63:0] imm_i,imm_b,imm_j;
  logic [127:0] product;
  logic [31:0] word_result;
  logic [63:0] high_ss,high_su;
  logic [2:0] f3;
  logic [6:0] f7,op;
  always_comb begin
    op=insn_i[6:0]; f3=insn_i[14:12]; f7=insn_i[31:25];
    imm_i={{52{insn_i[31]}},insn_i[31:20]};
    imm_b={{51{insn_i[31]}},insn_i[31],insn_i[7],insn_i[30:25],insn_i[11:8],1'b0};
    imm_j={{43{insn_i[31]}},insn_i[31],insn_i[19:12],insn_i[20],insn_i[30:21],1'b0};
    product={64'b0,a_i}*{64'b0,b_i};
    high_su=product[127:64]-(a_i[63]?b_i:64'b0);
    high_ss=high_su-(b_i[63]?a_i:64'b0);
    legal_o=1; simple_o=0; rd_write_o=1; control_o=0; taken_o=0;
    result_o=0; word_result=0; next_pc_o=pc_i+{61'b0,length_i}; target_o=next_pc_o;
    case(op)
      7'h37: begin result_o={{32{insn_i[31]}},insn_i[31:12],12'b0}; simple_o=1; end
      7'h17: begin result_o=pc_i+{{32{insn_i[31]}},insn_i[31:12],12'b0}; simple_o=1; end
      7'h6f: begin result_o=next_pc_o; target_o=pc_i+imm_j; next_pc_o=target_o; control_o=1; taken_o=1; end
      7'h67: begin
        legal_o=(f3==0); result_o=next_pc_o; target_o=(a_i+imm_i)&~64'd1;
        next_pc_o=target_o; control_o=1; taken_o=1;
      end
      7'h63: begin
        rd_write_o=0; control_o=1; target_o=pc_i+imm_b;
        case(f3)
          0: taken_o=(a_i==b_i); 1:taken_o=(a_i!=b_i);
          4: taken_o=($signed(a_i)<$signed(b_i)); 5:taken_o=($signed(a_i)>=$signed(b_i));
          6: taken_o=(a_i<b_i); 7:taken_o=(a_i>=b_i);
          default: legal_o=0;
        endcase
        if(taken_o)next_pc_o=target_o;
      end
      7'h13: begin
        simple_o=1;
        case(f3)
          0:result_o=a_i+imm_i;
          2:result_o={63'b0,$signed(a_i)<$signed(imm_i)};
          3:result_o={63'b0,a_i<imm_i};
          4:result_o=a_i^imm_i;
          6:result_o=a_i|imm_i;
          7:result_o=a_i&imm_i;
          1:begin result_o=a_i<<insn_i[25:20]; legal_o=(insn_i[31:26]==0); end
          5:begin
            if(insn_i[31:26]==0)result_o=a_i>>insn_i[25:20];
            else if(insn_i[31:26]==6'h10)result_o=$signed(a_i)>>>insn_i[25:20];
            else legal_o=0;
          end
        endcase
      end
      7'h1b: begin
        simple_o=1;
        case(f3)
          0:word_result=a_i[31:0]+imm_i[31:0];
          1:begin word_result=a_i[31:0]<<insn_i[24:20]; legal_o=(f7==0); end
          5:begin
            if(f7==0)word_result=a_i[31:0]>>insn_i[24:20];
            else if(f7==7'h20)word_result=$signed(a_i[31:0])>>>insn_i[24:20];
            else legal_o=0;
          end
          default: legal_o=0;
        endcase
        result_o=sext32(word_result);
      end
      7'h33: begin
        if(f7==1)begin
          case(f3)
            0:result_o=product[63:0]; 1:result_o=high_ss; 2:result_o=high_su; 3:result_o=product[127:64];
            4:begin
              if(b_i==0)result_o='1;
              else if(a_i==64'h8000000000000000 && b_i=='1)result_o=a_i;
              else result_o=$signed(a_i)/$signed(b_i);
            end
            5:result_o=(b_i==0)?'1:(a_i/b_i);
            6:begin
              if(b_i==0)result_o=a_i;
              else if(a_i==64'h8000000000000000 && b_i=='1)result_o=0;
              else result_o=$signed(a_i)%$signed(b_i);
            end
            7:result_o=(b_i==0)?a_i:(a_i%b_i);
          endcase
        end else begin
          simple_o=1;
          case(f3)
            0:begin result_o=insn_i[30]?a_i-b_i:a_i+b_i; legal_o=(f7==0||f7==7'h20); end
            1:begin result_o=a_i<<b_i[5:0]; legal_o=(f7==0); end
            2:begin result_o={63'b0,$signed(a_i)<$signed(b_i)}; legal_o=(f7==0); end
            3:begin result_o={63'b0,a_i<b_i}; legal_o=(f7==0); end
            4:begin result_o=a_i^b_i; legal_o=(f7==0); end
            5:begin result_o=insn_i[30]?64'($signed(a_i)>>>b_i[5:0]):a_i>>b_i[5:0]; legal_o=(f7==0||f7==7'h20); end
            6:begin result_o=a_i|b_i; legal_o=(f7==0); end
            7:begin result_o=a_i&b_i; legal_o=(f7==0); end
          endcase
        end
      end
      7'h3b: begin
        if(f7==1)begin
          case(f3)
            0:word_result=product[31:0];
            4:begin
              if(b_i[31:0]==0)word_result='1;
              else if(a_i[31:0]==32'h80000000 && b_i[31:0]=='1)word_result=a_i[31:0];
              else word_result=$signed(a_i[31:0])/$signed(b_i[31:0]);
            end
            5:word_result=(b_i[31:0]==0)?'1:(a_i[31:0]/b_i[31:0]);
            6:begin
              if(b_i[31:0]==0)word_result=a_i[31:0];
              else if(a_i[31:0]==32'h80000000 && b_i[31:0]=='1)word_result=0;
              else word_result=$signed(a_i[31:0])%$signed(b_i[31:0]);
            end
            7:word_result=(b_i[31:0]==0)?a_i[31:0]:(a_i[31:0]%b_i[31:0]);
            default:legal_o=0;
          endcase
        end else begin
          simple_o=1;
          case(f3)
            0:begin word_result=insn_i[30]?a_i[31:0]-b_i[31:0]:a_i[31:0]+b_i[31:0]; legal_o=(f7==0||f7==7'h20); end
            1:begin word_result=a_i[31:0]<<b_i[4:0]; legal_o=(f7==0); end
            5:begin word_result=insn_i[30]?32'($signed(a_i[31:0])>>>b_i[4:0]):a_i[31:0]>>b_i[4:0]; legal_o=(f7==0||f7==7'h20); end
            default:legal_o=0;
          endcase
        end
        result_o=sext32(word_result);
      end
      default:begin legal_o=0; rd_write_o=0; end
    endcase
    if(!legal_o)begin simple_o=0; rd_write_o=0; end
  end
endmodule
