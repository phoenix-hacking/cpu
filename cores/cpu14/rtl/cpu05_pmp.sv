`timescale 1ns/1ps
module cpu05_pmp(
  input logic [cpu05_pkg::PMP_ENTRIES-1:0][7:0] cfg_i,
  input logic [cpu05_pkg::PMP_ENTRIES-1:0][53:0] addr_i,
  input logic [1:0] privilege_i,
  input logic [63:0] address_i,
  input logic [4:0] bytes_i,
  input logic write_i,execute_i,
  output logic allow_o
);
  import cpu05_pkg::*;
  logic matched,permission,counting;
  logic [65:0] first_byte,limit,low_bound,high_bound,encoded,mask;
  integer trailing;
  always_comb begin
    first_byte={2'b0,address_i}; limit=first_byte+{61'b0,bytes_i};
    allow_o=(privilege_i==PRIV_M); matched=0; permission=0; counting=0;
    low_bound=0; high_bound=0; encoded=0; mask=0; trailing=0;
    for(int entry=0;entry<PMP_ENTRIES;entry++)begin
      low_bound=0; high_bound=0; encoded={12'b0,addr_i[entry]};
      case(cfg_i[entry][4:3])
        1:begin
          if(entry!=0)low_bound={10'b0,addr_i[entry-1],2'b0};
          high_bound={10'b0,addr_i[entry],2'b0};
        end
        2:begin low_bound={10'b0,addr_i[entry],2'b0}; high_bound=low_bound+4; end
        3:begin
          trailing=0; counting=1;
          for(int k=0;k<54;k++)begin
            if(counting && addr_i[entry][k])trailing++;
            else counting=0;
          end
          mask=(66'd1<<(trailing+1))-1;
          low_bound=(encoded&~mask)<<2;
          high_bound=low_bound+(66'd1<<(trailing+3));
        end
        default:;
      endcase
      if(!matched && cfg_i[entry][4:3]!=0 && low_bound<high_bound && first_byte<high_bound && limit>low_bound)begin
        matched=1;
        permission=(privilege_i==PRIV_M && !cfg_i[entry][7]) ||
          (execute_i?cfg_i[entry][2]:(write_i?cfg_i[entry][1]:cfg_i[entry][0]));
        allow_o=(first_byte>=low_bound && limit<=high_bound && permission);
      end
    end
    if(bytes_i==0 || address_i[63:56]!=0 || limit>66'h100000000000000)allow_o=0;
  end
endmodule
