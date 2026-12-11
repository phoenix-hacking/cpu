from hashlib import sha256
from pathlib import Path
import json
import sys

out=Path(sys.argv[1]).resolve()
out.mkdir(parents=True,exist_ok=True)
here=Path(__file__).resolve().parent
root=here.parents[5]
plat=here.parent
paths={
'core':root/'cores/cpu15/verification/inherited-platform/cpu13_core.sv',
'smp':root/'cores/cpu14/verification/inherited/adapters/cpu13_smp.sv',
'soc':plat/'cpu15_boot_soc.sv',
}
expected={
  "core": "afb34bcce388021601fa19c1b3aeee6bb98ba286dcf557276952f0aea22d8e4a",
  "smp": "6566755ace0506c0b00521e64423b4c8cadb5931b359ad8432b46fac390ce1e9",
  "soc": "b09f56873e2a849ffd27c151bddb3c1ea496b60d6a52b5464a1776b51651ac52"
}
assert {n:sha256(p.read_bytes()).hexdigest() for n,p in paths.items()}==expected, 'Unexpected baseline source'
def once(s,old,new):
    assert s.count(old)==1,old
    return s.replace(old,new,1)
s=paths['core'].read_text()
s=once(s,'module cpu13_core #(','module cpu15_boot_epoch_core #(')
s=once(s,'  parameter bit PREFETCH_ENABLE=1','  parameter int BOOT_TAGS=65536,\n  parameter bit PREFETCH_ENABLE=1')
s=once(s,'  input logic clk_i,rst_ni,','''  input logic fabric_epoch_idle_i,transport_recycle_ack_i,
  output logic transport_recycle_request_o,
  output logic [63:0] transport_recycles_o,
  output cpu14_qualification_pkg::reset_debug_t reset_debug_o,
  input logic clk_i,rst_ni,''')
s=once(s,'.PREFETCH_ENABLE(PREFETCH_ENABLE)) impl(','.PREFETCH_ENABLE(PREFETCH_ENABLE),.TRANSPORT_MAX_TAGS(BOOT_TAGS)) impl(')
s=once(s,"    .quiesce_i(1'b0),.warm_reset_i(1'b0),.external_coherent_idle_i(1'b1),.transport_recycle_ack_i(1'b0),\n    .transport_recycle_request_o(),.transport_recycles_o(),.quiescent_o(),.warm_reset_done_o(),.core_reset_no(),\n    .admission_stop_o(),.dispatch_blocked_o(),.dispatch_offer_o(),.occupied_o(),.reset_debug_o(),",
"""    .quiesce_i(1'b0),.warm_reset_i(1'b0),.external_coherent_idle_i(fabric_epoch_idle_i),
    .transport_recycle_ack_i,.transport_recycle_request_o,.transport_recycles_o,
    .quiescent_o(),.warm_reset_done_o(),.core_reset_no(),
    .admission_stop_o(),.dispatch_blocked_o(),.dispatch_offer_o(),.occupied_o(),.reset_debug_o,""")
(out/'cpu15_boot_epoch_core.sv').write_text(s)
s=paths['smp'].read_text()
s=once(s,'module cpu13_smp #(','module cpu15_boot_epoch_smp #(')
s=once(s,'  parameter bit PREFETCH_ENABLE=1','  parameter int BOOT_TAGS=65536,\n  parameter bit PREFETCH_ENABLE=1')
s=once(s,'  logic[1:0] req_valid,req_ready,rsp_valid,rsp_ready,reservation_clear;', '''  logic[1:0] req_valid,req_ready,rsp_valid,rsp_ready,reservation_clear;
  logic[1:0] fabric_req_valid,fabric_req_ready,recycle_request,recycle_ack;
  logic epoch_idle;
  wire [63:0] boot_recycles[2];
  cpu14_qualification_pkg::reset_debug_t boot_reset_debug[2];
  cpu15_boot_epoch_barrier epoch(.clk_i,.rst_ni,.recycle_request_i(recycle_request),
    .recycle_ack_o(recycle_ack),.externally_idle_o(epoch_idle),.hart_req_valid_i(req_valid),
    .hart_rsp_ready_i(rsp_ready),.hart_req_ready_o(req_ready),.fabric_req_valid_o(fabric_req_valid),
    .fabric_req_ready_i(fabric_req_ready),.fabric_rsp_valid_i(rsp_valid),
    .board_req_fire_i(mem_req_valid_o&&mem_req_ready_i),.board_rsp_fire_i(mem_rsp_valid_i&&mem_rsp_ready_o),
    .board_rsp_valid_i(mem_rsp_valid_i));
  always_ff @(posedge clk_i) if(rst_ni) begin
    assert(!dma_req_valid_i) else $fatal(1,"CPU15_BOOT_EPOCH_REQUIRES_NO_DMA");
    assert(hart_reset_i==0&&quiesce_i==0) else $fatal(1,"CPU15_BOOT_EPOCH_POWER_ON_PROFILE");
  end''')
s=once(s,'    cpu13_core #(','    cpu15_boot_epoch_core #(')
s=once(s,'.PREFETCH_ENABLE(PREFETCH_ENABLE)) cpu(','''.PREFETCH_ENABLE(PREFETCH_ENABLE),.BOOT_TAGS(BOOT_TAGS)) cpu(
      .fabric_epoch_idle_i(epoch_idle),.transport_recycle_ack_i(recycle_ack[h]),
      .transport_recycle_request_o(recycle_request[h]),.transport_recycles_o(boot_recycles[h]),
      .reset_debug_o(boot_reset_debug[h]),''')
s=once(s,'.clk_i,.rst_ni,.req_valid_i(req_valid),.req_ready_o(req_ready),.req_i(request)', '.clk_i,.rst_ni,.req_valid_i(fabric_req_valid),.req_ready_o(fabric_req_ready),.req_i(request)')
(out/'cpu15_boot_epoch_smp.sv').write_text(s)
s=paths['soc'].read_text()
s=once(s,'module cpu15_boot_soc #(','module cpu15_boot_epoch_soc #(')
s=once(s,'  parameter int WIDTH=6','  parameter int WIDTH=6,BOOT_TAGS=65536')
s=once(s,'  cpu13_smp #(','  cpu15_boot_epoch_smp #(')
s=once(s,'.L2_LINES(64)) cores_i(','.L2_LINES(64),.BOOT_TAGS(BOOT_TAGS)) cores_i(')
(out/'cpu15_boot_epoch_soc.sv').write_text(s)
(out/'source-sha.json').write_text(json.dumps({n:sha256(p.read_bytes()).hexdigest() for n,p in paths.items()},indent=2)+'\n')
