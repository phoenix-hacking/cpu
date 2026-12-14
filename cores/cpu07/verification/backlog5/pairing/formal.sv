`timescale 1ns/1ps
module cpu07_backlog5_pairing(
 input logic [31:0] a,b,
 input logic [1:0] present,fault,
 input logic resources,
 output logic bad,
 output logic [11:0] witness
);
  import cpu07_pkg::*;
  logic pair;
  pair_reason_t reason;
  cpu07_pairing dut(.valid0_i(present[0]),.valid1_i(present[1]),
    .fault0_i(fault[0]),.fault1_i(fault[1]),.resources_ready_i(resources),
    .instruction0_i(a),.instruction1_i(b),.pair_o(pair),.reason_o(reason));
  // Independent bit-mask legality oracle. It has no call into the DUT decoder.
  function automatic logic simple(input logic [31:0] i);
    case(i[6:0])
      7'h37,7'h17:return 1;
      7'h13:return (i[14:12]!=1&&i[14:12]!=5)||(i[14:12]==1&&i[31:26]==0)||
        (i[14:12]==5&&(i[31:26]==0||i[31:26]==6'h10));
      7'h1b:return i[14:12]==0||(i[14:12]==1&&i[31:25]==0)||
        (i[14:12]==5&&(i[31:25]==0||i[31:25]==7'h20));
      7'h33:return i[31:25]==0||(i[31:25]==7'h20&&(i[14:12]==0||i[14:12]==5));
      7'h3b:return (i[31:25]==0&&(i[14:12]==0||i[14:12]==1||i[14:12]==5))||
        (i[31:25]==7'h20&&(i[14:12]==0||i[14:12]==5));
      default:return 0;
    endcase
  endfunction
  logic rhs1,rhs2,raw,waw,expected;
  assign rhs1=b[6:0]==7'h13||b[6:0]==7'h1b||b[6:0]==7'h33||b[6:0]==7'h3b;
  assign rhs2=b[6:0]==7'h33||b[6:0]==7'h3b;
  assign raw=a[11:7]!=0&&((rhs1&&b[19:15]==a[11:7])||(rhs2&&b[24:20]==a[11:7]));
  assign waw=a[11:7]!=0&&a[11:7]==b[11:7];
  assign expected=&present&&!(|fault)&&resources&&simple(a)&&simple(b)&&!raw&&!waw;
  assign bad=pair!=expected || (pair && (!( &present)||(|fault)||!resources||raw||waw)) ||
    (reason==PAIR_ACCEPT)!=pair;
  always_comb begin
    witness=0;
    for(int i=0;i<8;i++)witness[i]=int'(reason)==i;
    witness[8]=pair&&a[11:7]==0&&rhs1&&b[19:15]==0;
    witness[9]=pair&&a[11:7]!=0&&b[11:7]!=0;
    witness[10]=pair&&a[6:0]==7'h1b&&b[6:0]==7'h3b;
    witness[11]=pair&&a[6:0]==7'h37&&b[6:0]==7'h17;
  end
endmodule
