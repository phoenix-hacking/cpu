`timescale 1ns/1ps
// RV64C with D compressed loads/stores. All reserved encodings trap; hints
// expand to architecturally harmless integer instructions (including x0).
module rv64c_decode(input logic [15:0] insn_i,
                    output logic [31:0] insn_o, output logic illegal_o);
  logic [4:0] rd,rs2,rp,sp;
  logic [31:0] imm;
  function automatic logic [31:0] it(input logic[11:0] v,input logic[4:0] s,
    input logic[2:0] f,input logic[4:0] d,input logic[6:0] op);
    return {v,s,f,d,op};
  endfunction
  function automatic logic [31:0] rt(input logic[6:0] f7,input logic[4:0] s2,s1,
    input logic[2:0] f,input logic[4:0] d,input logic word_op);
    return {f7,s2,s1,f,d,word_op?7'h3b:7'h33};
  endfunction
  function automatic logic [31:0] st(input logic[11:0] v,input logic[4:0] s2,s1,
    input logic[2:0] f,input logic fp);
    return {v[11:5],s2,s1,f,v[4:0],fp?7'h27:7'h23};
  endfunction
  always_comb begin
    rd=insn_i[11:7]; rs2=insn_i[6:2]; rp={2'b01,insn_i[4:2]}; sp={2'b01,insn_i[9:7]};
    imm=0; insn_o=32'h13; illegal_o=0;
    case(insn_i[1:0])
      2'b00: case(insn_i[15:13])
        0: begin
          imm={22'b0,insn_i[10:7],insn_i[12:11],insn_i[5],insn_i[6],2'b0};
          insn_o=it(imm[11:0],5'd2,0,rp,7'h13); illegal_o=(imm==0);
        end
        1,3: begin // FLD / LD
          imm={24'b0,insn_i[6:5],insn_i[12:10],3'b0};
          insn_o=it(imm[11:0],sp,3,rp,insn_i[14]?7'h03:7'h07);
        end
        2: begin
          imm={25'b0,insn_i[5],insn_i[12:10],insn_i[6],2'b0};
          insn_o=it(imm[11:0],sp,2,rp,7'h03);
        end
        5,7: begin // FSD / SD
          imm={24'b0,insn_i[6:5],insn_i[12:10],3'b0};
          insn_o=st(imm[11:0],rp,sp,3,!insn_i[14]);
        end
        6: begin
          imm={25'b0,insn_i[5],insn_i[12:10],insn_i[6],2'b0};
          insn_o=st(imm[11:0],rp,sp,2,0);
        end
        default: illegal_o=1;
      endcase
      2'b01: case(insn_i[15:13])
        0: begin
          imm={{26{insn_i[12]}},insn_i[12],insn_i[6:2]};
          insn_o=it(imm[11:0],rd,0,rd,7'h13);
        end
        1: begin // ADDIW, rd=0 reserved (RV32 JAL is absent)
          imm={{26{insn_i[12]}},insn_i[12],insn_i[6:2]};
          insn_o=it(imm[11:0],rd,0,rd,7'h1b); illegal_o=(rd==0);
        end
        2: begin
          imm={{26{insn_i[12]}},insn_i[12],insn_i[6:2]};
          insn_o=it(imm[11:0],0,0,rd,7'h13);
        end
        3: begin
          if(rd==2) begin
            imm={{22{insn_i[12]}},insn_i[12],insn_i[4:3],insn_i[5],insn_i[2],insn_i[6],4'b0};
            insn_o=it(imm[11:0],2,0,2,7'h13);
          end else begin
            imm={{14{insn_i[12]}},insn_i[12],insn_i[6:2],12'b0};
            insn_o={imm[31:12],rd,7'h37};
          end
          illegal_o=(imm==0);
        end
        4: case(insn_i[11:10])
          0,1: begin
            imm={21'b0,insn_i[10],4'b0,insn_i[12],insn_i[6:2]};
            insn_o=it(imm[11:0],sp,5,sp,7'h13);
          end
          2: begin
            imm={{26{insn_i[12]}},insn_i[12],insn_i[6:2]};
            insn_o=it(imm[11:0],sp,7,sp,7'h13);
          end
          3: begin
            if(insn_i[12]) begin
              illegal_o=insn_i[6];
              insn_o=rt(insn_i[5]?7'h00:7'h20,rp,sp,0,sp,1);
            end else case(insn_i[6:5])
              0: insn_o=rt(7'h20,rp,sp,0,sp,0);
              1: insn_o=rt(0,rp,sp,4,sp,0);
              2: insn_o=rt(0,rp,sp,6,sp,0);
              3: insn_o=rt(0,rp,sp,7,sp,0);
            endcase
          end
        endcase
        5: begin
          imm={{20{insn_i[12]}},insn_i[12],insn_i[8],insn_i[10:9],insn_i[6],insn_i[7],insn_i[2],insn_i[11],insn_i[5:3],1'b0};
          insn_o={imm[20],imm[10:1],imm[11],imm[19:12],5'b0,7'h6f};
        end
        6,7: begin
          imm={{23{insn_i[12]}},insn_i[12],insn_i[6:5],insn_i[2],insn_i[11:10],insn_i[4:3],1'b0};
          insn_o={imm[12],imm[10:5],5'b0,sp,2'b00,insn_i[13],imm[4:1],imm[11],7'h63};
        end
      endcase
      2'b10: case(insn_i[15:13])
        0: insn_o=it({6'b0,insn_i[12],insn_i[6:2]},rd,1,rd,7'h13);
        1,3: begin
          imm={23'b0,insn_i[4:2],insn_i[12],insn_i[6:5],3'b0};
          insn_o=it(imm[11:0],2,3,rd,insn_i[14]?7'h03:7'h07);
          illegal_o=insn_i[14] && rd==0;
        end
        2: begin
          imm={24'b0,insn_i[3:2],insn_i[12],insn_i[6:4],2'b0};
          insn_o=it(imm[11:0],2,2,rd,7'h03); illegal_o=(rd==0);
        end
        4: begin
          if(!insn_i[12]) begin
            if(rs2==0) begin insn_o=it(0,rd,0,0,7'h67); illegal_o=(rd==0); end
            else insn_o=rt(0,rs2,0,0,rd,0);
          end else begin
            if(rs2==0 && rd==0) insn_o=32'h00100073;
            else if(rs2==0) insn_o=it(0,rd,0,1,7'h67);
            else insn_o=rt(0,rs2,rd,0,rd,0);
          end
        end
        5,7: begin
          imm={23'b0,insn_i[9:7],insn_i[12:10],3'b0};
          insn_o=st(imm[11:0],rs2,2,3,!insn_i[14]);
        end
        6: begin
          imm={24'b0,insn_i[8:7],insn_i[12:9],2'b0};
          insn_o=st(imm[11:0],rs2,2,2,0);
        end
      endcase
      default: illegal_o=1;
    endcase
  end
endmodule
