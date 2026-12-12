"""Compose the exact trigger/ISA oracle with actual transport tag recycling."""
from pathlib import Path
from hashlib import sha256
import sys
b,d=map(lambda x:Path(x).resolve(),sys.argv[1:])
tb=b/'cpu15_policy_trigger_tb.sv';s=tb.read_text()
assert sha256(tb.read_bytes()).hexdigest()=='f7a4efac6a52b45ae5277302174b9314be26818cc3adc7bffae0a9622dd0913c'
def e(a,b):
 global s
 assert s.count(a)==1,a
 s=s.replace(a,b,1)
e('module cpu15_policy_trigger_tb','module cpu15_active_tag_recycle_tb')
e('  int seed=1,case_id,trace_index,completed_cases;', '''  localparam int TEST_TAGS=64;
  logic recycle_req,recycle_ack;
  logic[63:0] recycle_count;
  int ack_hold,expected_physical_id,provider_epoch,trigger_provider_epoch;
  int all_explore_exhaustions,live_explore_exhaustions;
  bit recycle_active_seen;
  int seed=1,case_id,trace_index,completed_cases;''')
e('.transport_recycle_ack_i(1\'b0),.transport_recycle_request_o(),.transport_recycles_o(),',
  '.transport_recycle_ack_i(recycle_ack),.transport_recycle_request_o(recycle_req),.transport_recycles_o(recycle_count),')
# Insert the supported transport parameter into the same actual production core.
e('cpu15_policy_core #(', 'cpu15_policy_core #(.TRANSPORT_MAX_TAGS(TEST_TAGS),')
e('    if(req_valid&&req_ready)begin\n      if(request.kind==MEM_WRITE)',
 '''    if(recycle_ack)begin
      check(!req_valid&&!rsp_valid&&provider_outstanding==0&&provider_accepted==provider_returned,
        "CPU15_ACTIVE_RECYCLE_CERTIFICATE","provider certificate was offered while old physical work remained");
      foreach(transport_owners[k])check(!transport_owners[k].sent||transport_owners[k].returned,
        "CPU15_ACTIVE_RECYCLE_OWNER","certification abandoned an accepted physical owner");
    end
    if(dut.reset_debug_o.exhausted&&runahead_debug.state==2&&!recycle_active_seen)begin
      recycle_active_seen=1;live_explore_exhaustions++;all_explore_exhaustions++;
      $display("CPU15_ACTIVE_RECYCLE_EXHAUSTED case=%0d cycle=%0d epoch=%0d provider_outstanding=%0d",
        case_id,case_cycles,provider_epoch,provider_outstanding);
    end
    if(req_valid&&req_ready)begin
      check(int'(request.id)==expected_physical_id&&expected_physical_id<TEST_TAGS&&!recycle_ack,
        "CPU15_ACTIVE_RECYCLE_UNIQUE","physical namespace was reused before certificate release");
      expected_physical_id++;
      if(request.kind==MEM_WRITE)''')
e('trigger_physical_seen=1;trigger_physical_id=request.id;trigger_request_cycle=case_cycles;',
  'trigger_physical_seen=1;trigger_provider_epoch=provider_epoch;trigger_physical_id=request.id;trigger_request_cycle=case_cycles;')
e('if(rsp_valid&&rsp_ready&&trigger_physical_seen&&response.id==trigger_physical_id)begin',
  'if(rsp_valid&&rsp_ready&&trigger_physical_seen&&trigger_response_cycle==0&&provider_epoch==trigger_provider_epoch&&response.id==trigger_physical_id)begin')
e('  task automatic run_case(input int which);','''  always @(negedge clk)if(rst_n&&active)begin
    if(recycle_ack)begin
      if(ack_hold>1)ack_hold--;
      else begin recycle_ack=0;ack_hold=0;end
    end else if(recycle_req)begin
      check(expected_physical_id==TEST_TAGS&&provider_outstanding==0&&!rsp_valid,
        "CPU15_ACTIVE_RECYCLE_BARRIER","recycle was not requested after exact exhaustion and physical drainage");
      recycle_ack=1;ack_hold=2;provider_epoch++;expected_physical_id=0;
      $display("CPU15_ACTIVE_RECYCLE_CERTIFIED case=%0d cycle=%0d epoch=%0d active_seen=%0d",
        case_id,case_cycles,provider_epoch,recycle_active_seen);
    end
  end

  task automatic run_case(input int which);''')
e('    matrix_offer=0;matrix_wait_start=0;matrix_physical_cycle=0;matrix_notification_cycle=0;',
  '''    recycle_ack=0;ack_hold=0;expected_physical_id=0;provider_epoch=0;trigger_provider_epoch=0;
    live_explore_exhaustions=0;recycle_active_seen=0;
    matrix_offer=0;matrix_wait_start=0;matrix_physical_cycle=0;matrix_notification_cycle=0;''')
e('''      if(which==4)check(case_pseudos==0&&case_prefetches==0&&trigger_seen,
        "CPU15_TRIGGER_ENTRY_RETURN","entry-return scenario performed exploration or omitted its trigger return");
      else check(case_pseudos>=23&&case_prefetches==2&&case_fetches>=23&&provider_reordered!=0,
        "CPU15_TRIGGER_RUNAHEAD_INVENTORY","real exploratory instruction, independent-read or response-reordering population missing");
      if(which==2||which==3||which==5||which==7)check(trigger_response_after_restore&&!trigger_seen&&case_pseudos==24,
        "CPU15_TRIGGER_LATE_TRIGGER","budget restoration did not precede the delayed original physical trigger");
      else check(trigger_seen,"CPU15_TRIGGER_TRIGGER_RETURN","trigger notification did not terminate the live epoch");''',
 '''      check(case_pseudos>0&&case_fetches>0&&trigger_physical_seen&&trigger_response_cycle>0,
        "CPU15_ACTIVE_RECYCLE_RUNAHEAD","no actual exploratory execution and matched original return");''')
e('    coverage.note_case(which);completed_cases++;',
 '''    check(recycle_count==64'(provider_epoch)&&(!runahead_enable||provider_epoch>0),
      "CPU15_ACTIVE_RECYCLE_INVENTORY","intended runahead run did not complete certified recycle");
    $display("CPU15_ACTIVE_RECYCLE_CASE case=%0d cycles=%0d records=%0d recycles=%0d live_exhaustion=%0d entries=%0d restores=%0d predicted=%0d",
      which,case_cycles,case_records,recycle_count,live_explore_exhaustions,case_entries,case_restores,prediction_seen);
    coverage.note_case(which);completed_cases++;''')
e('''    for(int which=0;which<CASES;which++)run_case(which);
    check(!failed&&completed_cases==CASES&&coverage.hits()==REQUIRED_POINTS,
      "CPU15_TRIGGER_COVERAGE","an independently checked functional bin was not observed");''',
 '''    for(int which=0;which<4;which++)run_case(which);
    check(!failed&&completed_cases==4&&all_explore_exhaustions>0,
      "CPU15_ACTIVE_RECYCLE_COVERAGE","no certified run ever exhausted within actual active exploration");''')
new=d/'cpu15_active_tag_recycle_tb.sv';new.write_text(s)
fs=(b/'sources.f').read_text().splitlines()
(d/'sources.f').write_text('\n'.join(fs[:-1]+[str(new)])+'\n')
