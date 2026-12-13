`timescale 1ns/1ps
// Always-on, side-effect-free 32-bit management read port. Link page n+1
// summarizes channel n even while the coherent fabric is stopped.
module cpu25_telemetry #(parameter int T=64,WIDTH=256,EXTRA=12,GAP=4)(
  input logic [7:0] index_i,input cpu25_pkg::health_t health_i[6],
  input cpu25_pkg::tiers_t tiers_i,input logic fault_i,input logic [15:0] generation_i,
  output logic [31:0] data_o
);
  always_comb begin
    data_o=0;
    case(index_i)
      0:data_o=32'h43505519;
      1:data_o={8'(T),8'd4,8'd2,8'd6};
      2:data_o={16'(WIDTH),8'(EXTRA),8'(GAP)};
      3:data_o={fault_i,15'b0,generation_i};
      4:data_o=32'h80000000;
      5:data_o=32'h80800000;
      6:data_o=32'h00800000;
      7:data_o=tiers_i.fast;
      8:data_o=tiers_i.slow;
      9:data_o=tiers_i.reads;
      10:data_o=tiers_i.writes;
      11:data_o=tiers_i.copy_lines;
      default: for(int i=0;i<6;i++) if(index_i[7:4]==4'(i+1)) begin
        case(index_i[3:0])
          0:data_o={21'b0,health_i[i].epoch,health_i[i].poison,health_i[i].empty,health_i[i].up};
          1:data_o=health_i[i].admitted;
          2:data_o=health_i[i].delivered;
          3:data_o=health_i[i].frames;
          4:data_o=health_i[i].resent;
          5:data_o=health_i[i].crc_errors;
          6:data_o=health_i[i].duplicate;
          7:data_o=health_i[i].bad_acks;
          8:data_o=health_i[i].retrains;
          9:data_o=health_i[i].busy;
          10:data_o=health_i[i].peak;
          11:data_o=health_i[i].acks;
          12:data_o=health_i[i].wire_bits;
          default:data_o=0;
        endcase
      end
    endcase
  end
endmodule
