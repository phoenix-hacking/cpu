"""Add supported tags and provider certification to the independent warm-reset fixture."""
from hashlib import sha256
from pathlib import Path
import sys
b,d=[Path(x).resolve() for x in sys.argv[1:3]]
p=b/'cpu15_reset_timer_trigger_tb.sv'; assert sha256(p.read_bytes()).hexdigest()==sys.argv[3]
s=p.read_text()
def e(a,b):
 global s
 assert s.count(a)==1,a
 s=s.replace(a,b,1)
e('module cpu15_reset_timer_trigger_tb #(', 'module cpu15_warm_certified_recycle_tb #(')
e('  int phase,seed=1,next_external_id,profile,reset_target_state;',
  '''  localparam int TEST_TAGS=64;
  logic recycle_req,recycle_ack;logic[63:0] recyclings;
  int epoch_number,ack_hold,first_recycled_send_cycle,certificate_cycle,duplicate_cycle;
  int phase,seed=1,next_external_id,profile,reset_target_state;''')
e('cpu15_policy_core #(', 'cpu15_policy_core #(.TRANSPORT_MAX_TAGS(TEST_TAGS),')
e(".transport_recycle_ack_i(1'b0),.transport_recycle_request_o(),.transport_recycles_o(),",
  '.transport_recycle_ack_i(recycle_ack),.transport_recycle_request_o(recycle_req),.transport_recycles_o(recyclings),')
e('''      check(request.id==16'(next_external_id),"CPU15_POLICY_RECOVERY_EXTERNAL_TAG","external tag was reused or skipped across warm reset");next_external_id++;''',
  '''      check(request.id==16'(next_external_id)&&next_external_id<TEST_TAGS&&!recycle_ack,
        "CPU15_WARM_RECYCLE_TAG","external tag reused or skipped before the certified reuse release");
      if(epoch_number>0&&next_external_id==0&&first_recycled_send_cycle==0)begin
        check(warm_completion_seen&&duplicate_done&&certificate_cycle!=0,
          "CPU15_WARM_RECYCLE_FIRST_NEW","new tag preceded reset completion, stale terminal or certified drainage");
        first_recycled_send_cycle=int'(cycles);
      end
      next_external_id++;''')
e('if(rsp_valid&&rsp_ready&&!inject_duplicate&&trigger_sent&&response.id==trigger_id)begin',
  'if(rsp_valid&&rsp_ready&&!inject_duplicate&&trigger_sent&&!trigger_returned&&response.id==trigger_id)begin')
e('inject_duplicate=0;duplicate_done=1;coverage.note(33);',
  'inject_duplicate=0;duplicate_done=1;duplicate_cycle=int\'(cycles);coverage.note(33);')
e('    phase=0;next_external_id=0;reset_target_state=-1;done=0;',
 '''    phase=0;next_external_id=0;reset_target_state=-1;done=0;
    recycle_ack=0;ack_hold=0;epoch_number=0;certificate_cycle=0;duplicate_cycle=0;first_recycled_send_cycle=0;''')
e('  task automatic initialize_case();','''  always @(negedge clk)if(rst_n&&active)begin
    if(recycle_ack)begin
      check(!req_valid&&!provider_rsp_valid&&provider_outstanding==0,
        "CPU15_WARM_RECYCLE_ACK_HOLD","physical traffic escaped the certified ACK hold");
      if(ack_hold>1)ack_hold--;
      else begin recycle_ack=0;ack_hold=0;end
    end else if(recycle_req)begin
      check(warm_completion_seen&&duplicate_done&&!inject_duplicate&&phase>=3&&
        next_external_id==TEST_TAGS&&provider_outstanding==0&&provider_accepted==provider_returned&&!provider_rsp_valid,
        "CPU15_WARM_RECYCLE_CERTIFICATE","certification preceded warm reset/stale cleanup or left provider ownership");
      foreach(owners[k])check(!owners[k].sent||owners[k].returned,
        "CPU15_WARM_RECYCLE_OWNER","a physical owner remained at certified reuse");
      epoch_number++;recycle_ack=1;ack_hold=2;next_external_id=0;certificate_cycle=int'(cycles);
    end
  end

  task automatic initialize_case();''')
e('''      $display("CPU15_POLICY_RECOVERY_CASE profile=''', '''      check(recyclings==1&&epoch_number==1&&duplicate_cycle>int'(local_reset_cycle)&&
        certificate_cycle>duplicate_cycle&&first_recycled_send_cycle>certificate_cycle,
        "CPU15_WARM_RECYCLE_ORDER","no exact warm reset to rejected duplicate to certified reuse lifecycle");
      $display("CPU15_WARM_CERTIFIED_RECYCLE width=%0d seed=%0d warm_local=%0d stale_cycle=%0d certificate=%0d fresh_tag_zero=%0d records=%0d recycles=%0d",
        WIDTH,seed,local_reset_cycle,duplicate_cycle,certificate_cycle,first_recycled_send_cycle,architectural_records,recyclings);
      $display("CPU15_POLICY_RECOVERY_CASE profile=''')
out=d/'cpu15_warm_certified_recycle_tb.sv';out.write_text(s)
f=(b/'sources.f').read_text().splitlines()
(d/'sources.f').write_text('\n'.join(f[:-1]+[str(out)])+'\n')
