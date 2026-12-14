`timescale 1ns/1ps
// Physical byte-range protection. First *intersecting* entry wins, including
// partial intersections; therefore a later permissive entry cannot rescue a
// straddling access. A widened endpoint prevents wraparound from granting it.
module cpu04_pmp (
  input logic [cpu04_pkg::PMP_ENTRIES-1:0][7:0] cfg_i,
  input logic [cpu04_pkg::PMP_ENTRIES-1:0][31:0] addr_i,
  input logic [1:0] privilege_i,
  input logic [31:0] address_i,
  input logic [4:0] bytes_i,
  input logic write_i,
  input logic execute_i,
  output logic allow_o,
  output logic [31:0] proof_bad,
  output logic [31:0] proof_witness
);
  import cpu04_pkg::*;
  logic matched;
  logic [33:0] first_byte, limit, low_bound, high_bound, encoded, mask;
  logic permission;
  integer trailing;
  logic counting;

  always_comb begin
    first_byte = {2'b00,address_i};
    limit = first_byte + {29'b0,bytes_i};
    allow_o = privilege_i == PRIV_M;
    matched = 1'b0;
    low_bound = '0;
    high_bound = '0;
    encoded = '0;
    mask = '0;
    permission = 1'b0;
    trailing = 0;
    counting = 1'b0;
    for (int entry=0; entry<PMP_ENTRIES; entry++) begin
      low_bound = '0;
      high_bound = '0;
      encoded = {2'b0,addr_i[entry]};
      case (cfg_i[entry][4:3])
        2'b01: begin // TOR includes the previous address even if it is OFF.
          if (entry != 0) low_bound = {addr_i[entry-1],2'b00};
          high_bound = {addr_i[entry],2'b00};
        end
        2'b10: begin
          low_bound = {addr_i[entry],2'b00};
          high_bound = low_bound + 34'd4;
        end
        2'b11: begin
          trailing = 0;
          counting = 1'b1;
          for (int bit_index=0; bit_index<32; bit_index++) begin
            if (counting && addr_i[entry][bit_index]) trailing++;
            else counting = 1'b0;
          end
          // An NAPOT encoding with n trailing ones denotes 2**(n+3) bytes.
          mask = (34'd1 << (trailing + 1)) - 34'd1;
          low_bound = (encoded & ~mask) << 2;
          high_bound = low_bound + (34'd1 << (trailing + 3));
        end
        default: ;
      endcase
      if (!matched && cfg_i[entry][4:3] != 0 && low_bound < high_bound &&
          first_byte < high_bound && limit > low_bound) begin
        matched = 1'b1;
        permission = (privilege_i == PRIV_M && !cfg_i[entry][7]) ||
                     (execute_i ? cfg_i[entry][2] :
                      (write_i ? cfg_i[entry][1] : cfg_i[entry][0]));
        allow_o = first_byte >= low_bound && limit <= high_bound && permission;
      end
    end
    if (bytes_i == 0 || limit > 34'h100000000) allow_o = 1'b0;
  end
  // An interval oracle uses (x XOR (x+1)) for the NAPOT mask, independently
  // of the DUT's trailing-bit loop. CSR proof establishes the high-address
  // mask assumed by this component's physical-address interface contract.
  logic [33:0] f_lo,f_hi,f_mask,f_first,f_end;
  logic f_found,f_expected,f_partial,f_denied_permission;
  integer f_selected;
  always_comb begin
    f_first={2'b0,address_i};f_end=f_first+{29'b0,bytes_i};
    f_found=0;f_expected=privilege_i==PRIV_M;f_selected=-1;
    f_partial=0;f_denied_permission=0;f_lo=0;f_hi=0;f_mask=0;
    for(integer e=0;e<PMP_ENTRIES;e=e+1)begin
      f_lo=0;f_hi=0;
      if(cfg_i[e][4:3]==1)begin
        f_lo=e==0 ? 0:{addr_i[e-1],2'b0};f_hi={addr_i[e],2'b0};
      end
      if(cfg_i[e][4:3]==2)begin f_lo={addr_i[e],2'b0};f_hi=f_lo+4;end
      if(cfg_i[e][4:3]==3)begin
        f_mask={2'b0,addr_i[e]}^({2'b0,addr_i[e]}+34'd1);
        f_lo=({2'b0,addr_i[e]}&~f_mask)<<2;
        f_hi=f_lo+((f_mask+34'd1)<<2);
      end
      if(!f_found&&cfg_i[e][4:3]!=0&&f_lo<f_hi&&f_first<f_hi&&f_end>f_lo)begin
        f_found=1;f_selected=e;
        f_partial=f_first<f_lo||f_end>f_hi;
        f_denied_permission=!(privilege_i==PRIV_M&&!cfg_i[e][7])&&
          !(execute_i ? cfg_i[e][2]:write_i ? cfg_i[e][1]:cfg_i[e][0]);
        f_expected=!f_partial&&!f_denied_permission;
      end
      assume(addr_i[e][31:30]==0);
    end
    if(bytes_i==0||f_end>34'h100000000)f_expected=0;
    proof_bad=0;proof_bad[0]=allow_o!=f_expected;
    proof_witness=0;
    proof_witness[0]=!f_found&&privilege_i==PRIV_U&&!allow_o&&bytes_i!=0;
    proof_witness[1]=!f_found&&privilege_i==PRIV_M&&allow_o;
    proof_witness[2]=f_found&&f_partial&&!allow_o&&privilege_i==PRIV_M;
    proof_witness[3]=f_found&&f_denied_permission&&!allow_o&&privilege_i==PRIV_M;
    proof_witness[4]=f_found&&f_selected==0&&allow_o;
    proof_witness[5]=f_found&&f_selected==PMP_ENTRIES-1&&allow_o;
    proof_witness[6]=f_found&&cfg_i[f_selected][4:3]==1&&allow_o;
    proof_witness[7]=f_found&&cfg_i[f_selected][4:3]==2&&allow_o;
    proof_witness[8]=f_found&&cfg_i[f_selected][4:3]==3&&allow_o;
    proof_witness[9]=f_end>34'h100000000&&!allow_o;
    proof_witness[10]=bytes_i==0&&!allow_o;
  end

endmodule
