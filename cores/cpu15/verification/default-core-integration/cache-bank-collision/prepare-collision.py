"""Generate a finite delayed-fill bank-arbitration workload using the unchanged provider."""
from hashlib import sha256
from pathlib import Path
import sys
parent,out=[Path(x).resolve() for x in sys.argv[1:]]
tb=parent/'cpu15_cache_pollution_tb.sv'
assert sha256(tb.read_bytes()).hexdigest()=='42cf7960dc7244a36df9fd4c9cb8f34b339787b190a96eb27bdd5702f194063e'
s=tb.read_text()
def e(a,b):
 global s
 if s.count(a)!=1: raise ValueError(a)
 s=s.replace(a,b,1)
e('module cpu15_cache_pollution_tb #(', 'module cpu15_cache_bank_collision_tb #(')
e('  int victim_lower, wrong_path_lower;', '''  int victim_lower, wrong_path_lower, bank_reject_overlap;
  longint unsigned root_return_cycle, collision_cycle;''')
e('.prefetch_address_i(READ_A)', ".prefetch_address_i(DATA+64'd64)")
e('      emit(ld(840,10,9),body);','      emit(ld(64,10,9),body);')
e("if(request.addr==DATA+64'd840)wrong_path_lower++;","if(request.addr==DATA+64'd64)wrong_path_lower++;")
e('    if(runahead_debug.fill_rejected)rejected_fills++;', '''    if(runahead_debug.fill_rejected)begin
      rejected_fills++;
      check(runahead_response.valid&&runahead_response.class_id==2&&!runahead_response.killed&&
        !runahead_response.response.error&&dut.ra_fill_address==DATA+64'd64&&dut.ra_fill_version==dut.ra_coherence_version&&
        dut.lower_rsp_valid&&dut.lower_rsp_ready&&dut.dcache.refill_bank_o[0]&&
        !(dut.dcache.req_valid_i&&dut.dcache.req_i.request.kind!=MEM_READ)&&
        root_return_cycle!=0&&cycles==root_return_cycle+1,
        "CPU15_BANK_COLLISION_OWNER","fill rejection did not exactly coincide with the genuine ordinary root bank refill");
      bank_reject_overlap++;collision_cycle=cycles;
    end''')
e("      latency=cycles-physical_start[int'(response.id)];physical_latency+=latency;",'''      if(!physical_owner[int'(response.id)].instruction&&physical_owner[int'(response.id)].addr==DATA&&
         physical_class[int'(response.id)]==0&&root_return_cycle==0)root_return_cycle=cycles;
      latency=cycles-physical_start[int'(response.id)];physical_latency+=latency;''')
e("    hold_trigger=cycles<held_until;commit_ready=1;", "    hold_trigger=cycles<held_until;hold_prefetch=hold_trigger;commit_ready=1;")
e('physical_writes=0;victim_lower=0;wrong_path_lower=0;', 'physical_writes=0;victim_lower=0;wrong_path_lower=0;bank_reject_overlap=0;root_return_cycle=0;collision_cycle=0;')
start=s.index('    $display("CPU15_POLLUTION_OBS ')
end=s.index('    completed_cases++;',start)
s=s[:start]+'''    $display("CPU15_BANK_COLLISION_OBS variant=%0d reject_overlap=%0d accepted=%0d rejects=%0d root_return=%0d overlap_cycle=%0d wrong_path=%0d",
      variant,bank_reject_overlap,accepted_fills,rejected_fills,root_return_cycle,collision_cycle,wrong_path_lower);
    if(external_runahead)
      check(bank_reject_overlap==1&&accepted_fills==0&&rejected_fills==1&&collision_cycle==root_return_cycle+1&&wrong_path_lower==0,
        "CPU15_BANK_COLLISION_EXPOSURE","expected same-bank suppression on buffered prefetch following ordinary physical return");
    else
      check(bank_reject_overlap==0&&accepted_fills==0&&rejected_fills==0&&root_return_cycle>0&&wrong_path_lower==0,
        "CPU15_BANK_COLLISION_BASELINE","runahead-disabled control produced an exploration event");
'''+s[end:]
out.mkdir(exist_ok=True)
new=out/'cpu15_cache_bank_collision_tb.sv';new.write_text(s)
files=(parent/'sources.f').read_text().splitlines()
(out/'sources.f').write_text('\n'.join(files[:-1]+[str(new)])+'\n')
