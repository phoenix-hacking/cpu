`timescale 1ns/1ps
// Four real decoder lanes over a 32-byte authorized-byte window. The transport
// may deliver only64 bits per refill; buffering supplies the wider decode port.
module cpu12_aligner4(
  input logic valid_i,input logic[63:0] pc_i,
  input logic[255:0] bytes_i,input logic[15:0] authorized_i,fault_i,
  input logic[63:0] cause_i[16],tval_i[16],
  output logic[3:0] valid_o,fault_o,
  output logic[31:0] raw_o[4],output logic[63:0] pc_o[4],cause_o[4],tval_o[4],
  output logic[2:0] length_o[4],output logic[2:0] count_o,
  output logic need_o,output logic[63:0] need_address_o
);
  always_comb begin
    int offset,index;
    logic stopped;
    logic[15:0] halfword;
    offset=int'(pc_i[3:0]);stopped=!valid_i;index=0;halfword=0;
    valid_o=0;fault_o=0;count_o=0;need_o=0;need_address_o=0;
    for(int lane=0;lane<4;lane++)begin
      raw_o[lane]=0;pc_o[lane]={pc_i[63:4],4'b0}+64'(offset);length_o[lane]=0;cause_o[lane]=0;tval_o[lane]=0;
      if(!stopped)begin
        index=offset/2;
        if(pc_i[0])begin
          valid_o[lane]=1;fault_o[lane]=1;cause_o[lane]=0;tval_o[lane]=pc_o[lane];stopped=1;count_o++;
        end else if(index>=16)begin need_o=1;need_address_o=pc_o[lane];stopped=1;end
        else if(fault_i[index])begin
          valid_o[lane]=1;fault_o[lane]=1;cause_o[lane]=cause_i[index];tval_o[lane]=tval_i[index];stopped=1;count_o++;
        end else if(!authorized_i[index])begin need_o=1;need_address_o=pc_o[lane];stopped=1;end
        else begin
          halfword=bytes_i[index*16+:16];
          if(halfword[1:0]!=3)begin valid_o[lane]=1;raw_o[lane]={16'b0,halfword};length_o[lane]=2;offset+=2;count_o++;end
          else if(index+1>=16)begin need_o=1;need_address_o=pc_o[lane]+2;stopped=1;end
          else if(fault_i[index+1])begin
            valid_o[lane]=1;fault_o[lane]=1;cause_o[lane]=cause_i[index+1];tval_o[lane]=tval_i[index+1];stopped=1;count_o++;
          end else if(!authorized_i[index+1])begin need_o=1;need_address_o=pc_o[lane]+2;stopped=1;end
          else begin
            valid_o[lane]=1;raw_o[lane]={bytes_i[(index+1)*16+:16],halfword};length_o[lane]=4;offset+=4;count_o++;
          end
        end
      end
    end
  end
endmodule
