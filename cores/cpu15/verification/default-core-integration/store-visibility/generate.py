from pathlib import Path
import sys
r,d=map(Path,sys.argv[1:])
s=(r/'cpu15_policy_core.sv').read_text()
def once(a,b):
 global s
 assert s.count(a)==1,a
 s=s.replace(a,b,1)
once('module cpu15_policy_core #','module cpu15_store_visibility_core #')
a='  cpu15_policy_warm_epoch_guard #'
once(a,"""  mem_req_t visibility_core_request;
  logic visibility_had_replay;
  logic [63:0] visibility_discarded_value,visibility_validated_store_q;
  always_ff @(posedge clk_i)begin
    if(!core_reset_no)begin
      visibility_had_replay<=0;
      visibility_discarded_value<=0;
      visibility_validated_store_q<=0;
    end else begin
      if(value_prediction_debug_o.replay_accepted&&value_prediction_debug_o.replay_reason==2'd1)begin
        visibility_had_replay<=1;
        visibility_discarded_value<=value_prediction_debug_o.predicted_value;
      end
      if(core_req_valid&&core_req_ready&&core_req.kind==MEM_WRITE&&core_req.addr==64'h80004040)
        visibility_validated_store_q<=core_req.wdata;
    end
  end
  always_comb begin
    visibility_core_request=core_req;
`ifdef CPU15_STORE_VISIBILITY_NEGATIVE
    // Verification-only: present the discarded prediction's dependent store
    // data to the real adapter before ownership capture; the offer, owner
    // and physical byte conservation checks all remain active.
    if(visibility_had_replay&&core_req.kind==MEM_WRITE&&
      core_req.addr==64'h80004040&&core_req.wstrb==8'hff)
      visibility_core_request.wdata=visibility_discarded_value+64'd3;
`endif
  end
"""+a)
once('.core_request_i(core_req),','.core_request_i(visibility_core_request),')
(d/'cpu15_store_visibility_core.sv').write_text(s)
b=Path('cores/cpu15/verification/selective-plan/live-observer/cpu15_selective_live_tb.sv')
s=b.read_text().replace('cpu15_selective_live_tb','cpu15_store_visibility_tb').replace('cpu15_policy_core #','cpu15_store_visibility_core #').replace('CPU15_SELECTIVE_LIVE_','CPU15_STORE_VISIBILITY_')
once('      if(request.kind==MEM_WRITE)authorize_store(request);', '''      if(request.kind==MEM_WRITE)begin
        if(request.addr==OUT)begin
          check(branch_seen&&model.x[5]==9&&model.x[6]==12&&dut.visibility_had_replay&&
            dut.visibility_validated_store_q==12&&dut.visibility_discarded_value==7,
            "CPU15_STORE_VISIBILITY_SETUP","did not reach a correctly recovered architectural producer and real memory store offer");
          $display("CPU15_STORE_VISIBILITY_PORT accepted=1 validated=%0d external=%0d addr=%h",
            dut.visibility_validated_store_q,request.wdata,request.addr);
        end
        authorize_store(request);
      end''')
(d/'cpu15_store_visibility_tb.sv').write_text(s)
