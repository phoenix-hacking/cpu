"""Exercise a genuinely held older store response and a retiring FENCE."""
import sys
from pathlib import Path
from hashlib import sha256
b,d=[Path(x).resolve() for x in sys.argv[1:]]
src=b/'cpu15_policy_trigger_tb.sv';s=src.read_text()
assert sha256(src.read_bytes()).hexdigest()=='f7a4efac6a52b45ae5277302174b9314be26818cc3adc7bffae0a9622dd0913c'
def e(a,b):
 global s
 assert s.count(a)==1,a
 s=s.replace(a,b,1)
e('module cpu15_policy_trigger_tb #(', 'module cpu15_older_store_fence_tb #(')
e('  logic fabric_rsp_valid,fabric_rsp_ready;', '''  logic fabric_rsp_valid,fabric_rsp_ready;
  bit store_held,store_was_held,store_committed_here;
  logic[15:0] held_store_id;
  logic[63:0] held_store_token,held_started,store_response_cycle,store_retire_cycle,fence_retire_cycle,prediction_admit_cycle;
  int stall_cycles,head_samples,blocked_load_samples;
  wire older_store_stall=store_held&&fabric_rsp_valid&&fabric_response.id==held_store_id;''')
e('    .response_valid_o(rsp_valid),.response_ready_i(rsp_ready),.response_o(response),',
  '    .response_valid_o(fabric_rsp_valid),.response_ready_i(fabric_rsp_ready),.response_o(fabric_response),')
e('  assign snoop=memory.fabric.ev.valid', '''  assign rsp_valid=fabric_rsp_valid&&!older_store_stall;
  assign fabric_rsp_ready=rsp_ready&&!older_store_stall;
  assign response=fabric_response;
  assign snoop=memory.fabric.ev.valid''')
e('    if(prediction_debug.admitted)begin',
 '''    if(older_store_stall)begin
      stall_cycles++;
      check(store_was_held&&owners.exists(held_store_token)&&!owners[held_store_token].retired&&
        pending_owners.size()!=0&&pending_owners[0]==held_store_token&&
        !prediction_debug.admitted&&!prediction_debug.active,
        "CPU15_OLDER_STORE_HEAD","a real held store is not the live head, or speculation escaped the older store");
      head_samples++;
      foreach(live[i])if(live[i].valid&&live[i].token>held_store_token&&live[i].uop.pc==LOAD_PC)
        blocked_load_samples++;
    end
    if(store_was_held&&!store_held&&rsp_valid&&rsp_ready&&response.id==held_store_id&&store_response_cycle==0)begin
      check(!response.error&&stall_cycles>=16,"CPU15_OLDER_STORE_RETURN","the real older store was not held then successfully returned");
      store_response_cycle=case_cycles;
    end
    if(prediction_debug.admitted)begin
      check(store_committed_here&&fence_retire_cycle>store_retire_cycle&&fence_retire_cycle<case_cycles,
        "CPU15_OLDER_FENCE_ORDER","trained younger load was admitted before the older real store and FENCE retired");
      prediction_admit_cycle=case_cycles;''')
e('      if(request.kind==MEM_WRITE)begin authorize_store(request);physical_writes++;case_stores++;end',
 '''      if(request.kind==MEM_WRITE)begin
        authorize_store(request);physical_writes++;case_stores++;
        if(request.addr==DATA&&!store_was_held)begin
          check(pending_owners.size()>0,"CPU15_OLDER_STORE_OWNER","selected real source-store lacks its oldest architectural owner");
          store_held=1;store_was_held=1;held_store_id=request.id;
          held_store_token=pending_owners[0];held_started=case_cycles;
        end
      end''')
e('      error_text=model.check(retired[n]);check(error_text=="","CPU15_TRIGGER_ARCHITECTURE",error_text);',
 '''      error_text=model.check(retired[n]);check(error_text=="","CPU15_TRIGGER_ARCHITECTURE",error_text);
      if(store_was_held&&token==held_store_token)begin
        check(store_response_cycle!=0&&store_response_cycle<=case_cycles&&retired[n].mem_write,
          "CPU15_OLDER_STORE_RETIRE","older store retired before the genuine held response");
        store_retire_cycle=case_cycles;store_committed_here=1;
      end
      if(retired[n].insn==32'h0ff0000f)begin
        check(store_committed_here&&case_cycles>store_retire_cycle,
          "CPU15_OLDER_FENCE_RETIRE","real FENCE retired before its older store");
        fence_retire_cycle=case_cycles;
      end''')
e('  always @(negedge clk)if(rst_n&&active)begin',
 '''  always @(negedge clk)if(rst_n&&active)begin
    if(store_held&&older_store_stall&&stall_cycles>=32)store_held=0;''')
e('    matrix_offer=0;matrix_wait_start=0;matrix_physical_cycle=0;matrix_notification_cycle=0;',
 '''    store_held=0;store_was_held=0;store_committed_here=0;held_store_id=0;held_store_token=0;
    held_started=0;store_response_cycle=0;store_retire_cycle=0;fence_retire_cycle=0;prediction_admit_cycle=0;
    stall_cycles=0;head_samples=0;blocked_load_samples=0;
    matrix_offer=0;matrix_wait_start=0;matrix_physical_cycle=0;matrix_notification_cycle=0;''')
e('    coverage.note_case(which);completed_cases++;',
 '''    check(store_was_held&&store_committed_here&&stall_cycles==32&&head_samples==stall_cycles&&
      held_started<store_response_cycle&&store_response_cycle<=store_retire_cycle&&store_retire_cycle<fence_retire_cycle&&
      (value_prediction_enable?(prediction_admit_cycle>fence_retire_cycle):prediction_admit_cycle==0),
      "CPU15_OLDER_STORE_COVERAGE","older store/FENCE observation or prediction control did not occur");
    $display("CPU15_OLDER_STORE_FENCE_CASE case=%0d stores_held=%0d stall_cycles=%0d head_samples=%0d younger_visible=%0d store_return=%0d store_retire=%0d fence_retire=%0d prediction=%0d records=%0d",
      which,store_was_held,stall_cycles,head_samples,blocked_load_samples,store_response_cycle,store_retire_cycle,fence_retire_cycle,prediction_admit_cycle,case_records);
    coverage.note_case(which);completed_cases++;''')
e('''    for(int which=0;which<CASES;which++)run_case(which);
    check(!failed&&completed_cases==CASES&&coverage.hits()==REQUIRED_POINTS,
      "CPU15_TRIGGER_COVERAGE","an independently checked functional bin was not observed");''',
 '''    for(int which=0;which<2;which++)run_case(which);
    check(!failed&&completed_cases==2,"CPU15_OLDER_STORE_CASES","missing enabled/disabled held store controls");''')
x=d/'cpu15_older_store_fence_tb.sv';x.write_text(s)
fs=(b/'sources.f').read_text().splitlines()
(d/'sources.f').write_text('\n'.join(fs[:-1]+[str(x)])+'\n')
