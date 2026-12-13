`timescale 1ns/1ps
// S-domain MSI delivery, four wired inputs. Capture the target only at
// forwarding. Source modes 1,4,5,6,7 are detached, edge+/- and level+/-.
module cpu23_aplic(
  input logic clk,rst_n,input logic [4:1] pins,
  input logic write_i,input logic [13:0] addr,input logic [31:0] value,
  output logic [31:0] readback,output logic send,output logic [31:0] target
);
  logic ie;
  logic [4:1] last,pending,enable_bits,events,rectified;
  logic [2:0] mode[1:4],pick;
  logic [31:0] route[1:4];
  always_comb begin
    readback=0;pick=0;target=0;
    case(addr)
      0:readback=32'h80000004 | (32'(ie)<<8);
      'h1c00:readback[4:1]=pending;
      'h1d00:readback[4:1]=rectified;
      'h1e00,'h1f00:readback[4:1]=enable_bits;
      default:;
    endcase
    for(int i=4;i>=1;i--) begin
      if(addr==14'(i*4)) readback=32'(mode[i]);
      if(addr==14'('h3000+i*4)) readback=route[i];
      if(ie && pending[i] && enable_bits[i] && mode[i]!=0) begin pick=3'(i);target=route[i];end
    end
    send=pick!=0;
  end
  for(genvar i=1;i<=4;i++) begin: source
    assign rectified[i]=mode[i][2] && (pins[i]^mode[i][0]);
    assign events[i]=rectified[i] && !last[i];
    always_ff @(posedge clk) begin
      if(!rst_n) begin
        mode[i]<=0;last[i]<=0;pending[i]<=0;enable_bits[i]<=0;route[i]<=0;
      end else begin
        last[i]<=rectified[i];
        if(pick==3'(i)) pending[i]<=0;
        if(write_i && mode[i]!=0) begin
          if((addr=='h1c00 && value[i]) || (addr=='h1cdc && value==i)) pending[i]<=1;
          if((addr=='h1d00 && value[i]) || (addr=='h1ddc && value==i)) pending[i]<=0;
          if((addr=='h1e00 && value[i]) || (addr=='h1edc && value==i)) enable_bits[i]<=1;
          if((addr=='h1f00 && value[i]) || (addr=='h1fdc && value==i)) enable_bits[i]<=0;
          if(addr==14'('h3000+4*i)) route[i]<=value&32'h000c303f;
        end
        if(events[i]) pending[i]<=1;
        if(write_i && addr==14'(4*i)) begin
          mode[i]<=value[10] || value[2:0] inside {2,3} ? 0 : value[2:0];
          pending[i]<=0;enable_bits[i]<=0;last[i]<=0;
        end
      end
    end
  end
  always_ff @(posedge clk) begin
    if(!rst_n) ie<=0;
    else if(write_i && addr==0) ie<=value[8];
  end
endmodule
