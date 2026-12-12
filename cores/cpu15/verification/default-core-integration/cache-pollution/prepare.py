"""Generate a new, one-workload cache-pollution ablation from the archived oracle."""
import hashlib,json,sys
from pathlib import Path
repo,d=[Path(p).resolve() for p in sys.argv[1:]]
src=repo/'cores/cpu15/verification/evaluation/cpu15_evaluation_tb.sv'
s=src.read_text()
assert hashlib.sha256(src.read_bytes()).hexdigest()=='b594ed9e6cd851ea7eef0e6e304b99090498d04c86c95eb07cea0124de756d6a'
def edit(a,b):
 global s
 if s.count(a)!=1:raise ValueError(a)
 s=s.replace(a,b,1)
edit('module cpu15_evaluation_tb #(', 'module cpu15_cache_pollution_tb #(')
edit('  int trace_file;', '  int trace_file;\n  int victim_lower, wrong_path_lower;')
edit('    if(workload==3)begin\n', '''    if(workload==4)begin
      // A and B address the same direct-mapped cache slot but the root does not.
      emit(ld(776,10,8),pc); // demand prime A
      emit(ref_jump(int'(LOAD_PC-pc),1),pc);
      emit(sd(1536,7,10),pc);
      finish_pc=pc;emit(32'h00100073,pc);
      body=LOAD_PC;
      emit(ld(0,10,5),body); // root data is known nonzero only after return
      emit(32'h00029663,body); // bne x5,x0,+12: architectural path skips B
      emit(ld(840,10,9),body); // exploratory path, only when poison suppresses branch
      emit(32'h00100073,body); // stop explorer, not on architectural path
      emit(ld(776,10,7),body); // re-read A on architectural path
      emit(32'h00008067,body);
      return;
    end
    if(workload==3)begin
''')
edit("      physical_class[int'(request.id)]=runahead_send.class_id;",'''      physical_class[int'(request.id)]=runahead_send.class_id;
      if(!request.instruction&&request.kind==MEM_READ&&runahead_send.class_id==0)begin
        if(request.addr==DATA+64'd776)victim_lower++;
        if(request.addr==DATA+64'd840)wrong_path_lower++;
      end''')
edit('    cycles=0;records=0;loads=0;stores=0;physical_reads=0;physical_writes=0;',
     '    cycles=0;records=0;loads=0;stores=0;physical_reads=0;physical_writes=0;victim_lower=0;wrong_path_lower=0;')
edit('    completed_cases++;total_records+=records;total_comparisons+=trace_comparisons;', '''    $display("CPU15_POLLUTION_OBS variant=%0d victims=%0d ordinary_wrong_path=%0d accepted=%0d evictions=%0d misses=%0d",
      variant,victim_lower,wrong_path_lower,accepted_fills,fill_evictions,pollution_misses);
    if(external_runahead)
      check(victim_lower==2&&wrong_path_lower==0&&accepted_fills==1&&fill_evictions==1&&pollution_misses==1,
        "CPU15_POLLUTION_EXPOSURE","expected one real losing demand and a replacement-only miss caused by exploratory B");
    else
      check(victim_lower==1&&wrong_path_lower==0&&accepted_fills==0&&fill_evictions==0&&pollution_misses==0,
        "CPU15_POLLUTION_BASELINE","demand-only control did not retain A");
    completed_cases++;total_records+=records;total_comparisons+=trace_comparisons;''')
edit('for(int w=0;w<4;w++)for(int v=0;v<4;v++)run_case(w,v);','for(int v=0;v<4;v++)run_case(4,v);')
edit('completed_cases==16','completed_cases==4')
d.mkdir(exist_ok=True)
tb=d/'cpu15_cache_pollution_tb.sv'
tb.write_text(s)
files=json.loads((src.parent/'sources.json').read_text())['sources']
assert files[-1].endswith('/cpu15_evaluation_tb.sv')
(d/'sources.f').write_text('\n'.join(files[:-1]+[str(tb)])+'\n')
