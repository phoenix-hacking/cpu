"""Generate owned same-address requests with a genuine ordinary root held separately."""
from hashlib import sha256
from pathlib import Path
import sys
root, parent, out=[Path(x).resolve() for x in sys.argv[1:]]
p=parent/'cpu15_cache_pollution_tb.sv'
assert sha256(p.read_bytes()).hexdigest()=='42cf7960dc7244a36df9fd4c9cb8f34b339787b190a96eb27bdd5702f194063e'
s=p.read_text()
m=root/'cores/cpu15/verification/wave3/cpu15_runahead_memory_model.sv'
assert sha256(m.read_bytes()).hexdigest()=='26a4e3e942fa09413a9e50d81f40fa7f6cd171e667b7eb9a98a352eddaa3670e'
new=m.read_text()
def edt(txt,a,b):
 if txt.count(a)!=1: raise ValueError(a)
 return txt.replace(a,b,1)
def e(a,b):
 global s
 s=edt(s,a,b)
new=edt(new,'module cpu15_runahead_memory_model #(', 'module cpu15_root_select_memory_model #(')
new=edt(new,'  input logic release_trigger_now_i,','  input logic release_trigger_now_i,\n  input logic [15:0] held_root_id_i,')
new=edt(new,'held_trigger=hold_trigger_i&&!responses[n].request.instruction&&responses[n].request.kind==MEM_READ&&',
           'held_trigger=hold_trigger_i&&responses[n].request.id==held_root_id_i&&!responses[n].request.instruction&&responses[n].request.kind==MEM_READ&&')
e('module cpu15_cache_pollution_tb #(', 'module cpu15_cache_late_fill_tb #(')
e('  int victim_lower, wrong_path_lower;', '''  int victim_lower, wrong_path_lower, genuine_overlap;
  logic [15:0] held_root_id;
  longint unsigned late_accept_cycle, original_return_cycle;''')
e('  cpu15_runahead_memory_model memory(', '  cpu15_root_select_memory_model memory(')
e("    .release_trigger_now_i(1'b0),", "    .release_trigger_now_i(1'b0),.held_root_id_i(held_root_id),")
e('      emit(32\'h00029663,body); // bne x5,x0,+12: architectural path skips B\n      emit(ld(840,10,9),body); // exploratory path, only when poison suppresses branch',
  '''      emit(32'h00029863,body); // bne x5,x0,+16: architecture skips exploratory reads
      emit(ld(0,10,9),body); // exploration reads root address under its OWN transport ID
      emit(ld(64,10,9),body); // second exploratory fill conflicts with the first, same slot''')
e('if(!request.instruction&&request.addr==DATA)begin',
  'if(!request.instruction&&request.addr==DATA&&runahead_send.class_id==0)begin\n          held_root_id=request.id;')
e('        if(request.addr==DATA+64\'d840)wrong_path_lower++;', "        if(request.addr==DATA+64'd64)wrong_path_lower++;")
e('      fills.push_back(item);fill_at_slot[slot]=fills.size()-1;accepted_fills++;',
 '''      if(address==DATA)begin
        check(physical_owner.exists(int'(held_root_id))&&item.late&&runahead_response.valid&&
          runahead_response.class_id==2&&response.id!=held_root_id&&!response.error,
          "CPU15_LATE_FILL_OWNER","accepted same-address prefetch lacked two actual independently owned reads");
        genuine_overlap++;late_accept_cycle=cycles;
      end
      fills.push_back(item);fill_at_slot[slot]=fills.size()-1;accepted_fills++;''')
e('      latency=cycles-physical_start[int\'(response.id)];physical_latency+=latency;',
 '''      if(response.id==held_root_id&&!physical_owner[int'(response.id)].instruction&&physical_owner[int'(response.id)].addr==DATA&&
         physical_class[int'(response.id)]==0&&original_return_cycle==0)original_return_cycle=cycles;
      latency=cycles-physical_start[int'(response.id)];physical_latency+=latency;''')
e('physical_writes=0;victim_lower=0;wrong_path_lower=0;',
 'physical_writes=0;victim_lower=0;wrong_path_lower=0;genuine_overlap=0;held_root_id=0;late_accept_cycle=0;original_return_cycle=0;')
start=s.index('    $display("CPU15_POLLUTION_OBS ')
end=s.index('    completed_cases++;',start)
s=s[:start]+'''    $display("CPU15_LATE_FILL_OBS variant=%0d overlap=%0d late=%0d fills=%0d late_accept=%0d root_return=%0d wrong_path=%0d",
      variant,genuine_overlap,late_fills,accepted_fills,late_accept_cycle,original_return_cycle,wrong_path_lower);
    if(external_runahead)
      check(genuine_overlap==1&&late_fills==1&&accepted_fills==2&&late_accept_cycle>0&&original_return_cycle>late_accept_cycle&&wrong_path_lower==0,
        "CPU15_LATE_FILL_EXPOSURE","same-address late fill was not classified with the independent root still outstanding");
    else
      check(genuine_overlap==0&&late_fills==0&&accepted_fills==0&&original_return_cycle>0&&wrong_path_lower==0,
        "CPU15_LATE_FILL_BASELINE","runahead-disabled controls issued an exploratory read");
'''+s[end:]
out.mkdir(exist_ok=True)
tb=out/'cpu15_cache_late_fill_tb.sv'
tb.write_text(s)
provider=out/'cpu15_root_select_memory_model.sv'
provider.write_text(new)
files=(parent/'sources.f').read_text().splitlines()
files=[str(provider) if x==str(m.relative_to(root)) else x for x in files[:-1]]
assert files.count(str(provider))==1
(out/'sources.f').write_text('\n'.join(files+[str(tb)])+'\n')
