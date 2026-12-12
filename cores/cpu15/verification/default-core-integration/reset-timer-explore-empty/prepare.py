"""Drive genuine root response on the accepted checkpoint acknowledgement edge."""
from hashlib import sha256
from pathlib import Path
import sys
base,out=[Path(x).resolve() for x in sys.argv[1:]]
src=base/'cpu15_reset_timer_entry_empty_tb.sv'
assert sha256(src.read_bytes()).hexdigest()=='e1e0b95c10acf00de50efda47f2c8b511b6dcae79c89d2bf8cc4cd566929e1fb'
s=src.read_text()
def e(a,b):
 global s
 assert s.count(a)==1,a
 s=s.replace(a,b,1)
e('module cpu15_reset_timer_entry_empty_tb #(', 'module cpu15_reset_timer_explore_empty_tb #(')
e(".release_trigger_now_i(1'b0)",'.release_trigger_now_i(active&&phase==0&&runahead_debug.acknowledged)')
e('later ENTRY lacks eligible timer, registered trigger completion or zero ownership',
  'first EXPLORE lacks eligible timer, registered trigger completion or zero ownership')
e('runahead_debug.state==1&&!runahead_debug.acknowledged,',
  'runahead_debug.state==1&&runahead_debug.acknowledged,')
e('real trigger did not return in ENTRY before checkpoint acknowledgement and warm reset',
  'real trigger did not return on the accepted ENTRY checkpoint acknowledgement edge')
e('    if(phase==0&&!trigger_returned&&runahead_debug.state==1&&trigger_buffered)hold_trigger=0;\n','')
e('RESET_EARLY_EXPLORE:target=runahead_debug.state==2&&pseudos==0&&prefetch_admissions==0;',
  'RESET_EARLY_EXPLORE:target=runahead_debug.state==2&&capture_seen&&trigger_returned&&ack_seen&&pseudos==0&&prefetch_admissions==0;')
e('warm reset was not offered in zero-owner ENTRY after real root drainage',
  'warm reset was not offered in zero-owner first EXPLORE after same-ack root drainage')
e('for(profile=RESET_ENTRY;profile<=RESET_ENTRY;profile++)',
  'for(profile=RESET_EARLY_EXPLORE;profile<=RESET_EARLY_EXPLORE;profile++)')
e('CPU15_RESET_TIMER_ENTRY_EMPTY_CHECKED','CPU15_RESET_TIMER_EXPLORE_EMPTY_CHECKED')
out.mkdir(exist_ok=True)
tb=out/'cpu15_reset_timer_explore_empty_tb.sv';tb.write_text(s)
files=(base/'sources.f').read_text().splitlines()
(out/'sources.f').write_text('\n'.join(files[:-1]+[str(tb)])+'\n')
