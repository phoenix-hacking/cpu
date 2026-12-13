`timescale 1ns/1ps
// Firmware owns save and restore. The retained mailbox takes ownership
// only at a drained scheduler boundary and publishes the complete image.
module cpu24_migration import cpu24_pkg::*; (
  input logic clk,rst_n,request_i,source_quiet_i,target_quiet_i,allowed_i,
  input capability_t src_i,dst_i,input profile_t required_i,
  input image_t saved_i,input logic [11:0] irq_i,
  output logic ready_o,rejected_o,restore_o,
  input logic restored_i,output image_t image_o,output logic [6:0] target_o,
  output logic [11:0] pending_o,output logic transferred_o
);
  function automatic logic supports(profile_t p,profile_t need);
    return (p.isa & need.isa)==need.isa && p.vlen==need.vlen && p.elen==need.elen &&
      p.flen==need.flen && (p.privileges & need.privileges)==need.privileges &&
      (p.vm_modes & need.vm_modes)==need.vm_modes && p.vector_profile==need.vector_profile;
  endfunction
  wire compatible=allowed_i && src_i.hart!=dst_i.hart &&
                  supports(src_i.profile,required_i) && supports(dst_i.profile,required_i);
  assign ready_o=rst_n && !restore_o && source_quiet_i && target_quiet_i;
  always_ff @(posedge clk) begin
    rejected_o<=0;transferred_o<=0;
    if(!rst_n) begin
      restore_o<=0;pending_o<=0;image_o<='0;target_o<=0;
    end else if(restore_o) begin
      pending_o<=pending_o | irq_i;
      if(restored_i) begin
        transferred_o<=1;restore_o<=0;image_o<='0;
      end
    end else if(ready_o && request_i) begin
      if(!compatible) rejected_o<=1;
      else begin
        image_o<=saved_i;target_o<=dst_i.hart;restore_o<=1;pending_o<=irq_i;
      end
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk) disable iff(!rst_n)
    restore_o && !restored_i |=> restore_o && $stable(target_o) && $stable(image_o));
`endif
endmodule
