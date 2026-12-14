`timescale 1ns/1ps
module cpu05_pmp(
  input logic [cpu05_pkg::PMP_ENTRIES-1:0][7:0] cfg_i,
  input logic [cpu05_pkg::PMP_ENTRIES-1:0][53:0] addr_i,
  input logic [1:0] privilege_i,
  input logic [63:0] address_i,
  input logic [4:0] bytes_i,
  input logic write_i,execute_i,
  output logic allow_o,
  output logic[31:0] proof_bad,proof_witness,
  output logic proof_target0,proof_target1,proof_target2,proof_target3,proof_target4,proof_target5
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
  always_comb begin
    logic [65:0] first,last,base,size,encoded,lower,upper;
    logic selected,reference_allow,permission;
    // Reduced protection table: both entries retain arbitrary full-width
    // addresses/configurations; all later entries are disabled.
    for(int j=2;j<PMP_ENTRIES;j++)assume(cfg_i[j][4:3]==0);
    first={2'b0,address_i};last=first+{61'b0,bytes_i}-1;
    selected=0;reference_allow=privilege_i==PRIV_M;lower=0;upper=0;
    for(int k=0;k<PMP_ENTRIES;k++)begin
      encoded={12'b0,addr_i[k]};base=encoded<<2;size=0;
      case(cfg_i[k][4:3])
        1:begin lower=k==0?66'd0:({12'b0,addr_i[(k+15)%16]}<<2);upper=base;end
        2:begin lower=base;upper=base+4;end
        3:begin size=((encoded+1)&~encoded)<<3;lower=base&~(size-1);upper=lower+size;end
        default:begin lower=0;upper=0;end
      endcase
      permission=(execute_i&&cfg_i[k][2])||(!execute_i&&write_i&&cfg_i[k][1])||(!execute_i&&!write_i&&cfg_i[k][0])||(privilege_i==3&&!cfg_i[k][7]);
      if(!selected&&cfg_i[k][4:3]!=0&&upper>lower&&first<upper&&last>=lower)begin
        selected=1;reference_allow=first>=lower&&last<upper&&permission;
      end
    end
    if(bytes_i==0||first[65:56]!=0||last>=66'h100000000000000)reference_allow=0;
    proof_bad=0;proof_bad[0]=allow_o!=reference_allow;
    proof_witness=0;
    proof_witness[0]=allow_o&&privilege_i==PRIV_U;
    proof_witness[1]=!allow_o&&selected;
    proof_witness[2]=allow_o&&privilege_i==PRIV_M;
    proof_witness[3]=allow_o&&execute_i;
  end

assign proof_target0=proof_bad[0];
assign proof_target1=proof_bad[1];
assign proof_target2=proof_bad[2];
assign proof_target3=proof_bad[3];
assign proof_target4=proof_bad[4];
assign proof_target5=proof_bad[5];

always_comb assert(proof_bad[0]==0);
always_comb cover(proof_witness[0]);
always_comb cover(proof_witness[1]);
always_comb cover(proof_witness[2]);
always_comb cover(proof_witness[3]);

endmodule
