`timescale 1ns/1ps
// Quotas constrain new allocations only. A new owner below quota can
// reclaim a way from the other owner, including after a live resize.
module cpu21_mesh_partition(
  input logic partitioned_i,domain_i,input logic [2:0] quota0_i,
  input logic [3:0] valid_i,owners_i,output logic [3:0] eligible_o
);
  logic [3:0] own;
  logic [2:0] quota;
  always_comb begin
    own=valid_i & ~(owners_i ^ {4{domain_i}});
    quota=domain_i ? 3'd4-quota0_i : quota0_i;
    if(!partitioned_i) eligible_o='1;
    else if(quota0_i>4 || quota==0) eligible_o='0;
    else if($countones(own)>=int'(quota)) eligible_o=own;
    else eligible_o=~own;
  end
endmodule
