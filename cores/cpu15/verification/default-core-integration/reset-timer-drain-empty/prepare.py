"""Offer warm reset in zero-owner DRAIN, after a genuine trigger exits EXPLORE."""
from hashlib import sha256
from pathlib import Path
import sys
base,out=[Path(x).resolve() for x in sys.argv[1:]]
src=base/'cpu15_reset_timer_explore_empty_tb.sv'
assert sha256(src.read_bytes()).hexdigest()=='c03634374ff8207b71b7d66dc56541f5bf3fe25bd6bc5b763f23cc1ad433d3f1'
s=src.read_text()
def e(a,b):
 global s
 assert s.count(a)==1,a
 s=s.replace(a,b,1)
e('module cpu15_reset_timer_explore_empty_tb #(', 'module cpu15_reset_timer_drain_empty_tb #(')
e('trigger_returned&&runahead_debug.trigger_return&&provider_outstanding==0&&',
  "trigger_returned&&runahead_debug.exit_reason==3'd1&&!runahead_debug.trigger_return&&provider_outstanding==0&&")
e('first EXPLORE lacks eligible timer, registered trigger completion or zero ownership',
  'DRAIN lacks eligible timer, prior registered trigger completion or zero ownership')
e('first EXPLORE reset included a pseudo instruction or prefetch',
  'zero-owner DRAIN reset was preceded by an unexpected pseudo instruction or prefetch')
e('RESET_EARLY_EXPLORE:target=runahead_debug.state==2&&capture_seen&&trigger_returned&&ack_seen&&pseudos==0&&prefetch_admissions==0;',
  "RESET_EARLY_EXPLORE:target=runahead_debug.state==3&&runahead_debug.exit_reason==3'd1&&capture_seen&&trigger_returned&&ack_seen&&pseudos==0&&prefetch_admissions==0;")
e('trigger_returned&&timer_response_cycle==cycles&&runahead_debug.trigger_return&&',
  "trigger_returned&&timer_response_cycle+1==cycles&&!runahead_debug.trigger_return&&")
e('warm reset was not offered in zero-owner first EXPLORE after same-ack root drainage',
  'warm reset was not offered in zero-owner DRAIN after registered trigger exit')
e('RESET_EARLY_EXPLORE:coverage.note(25);','RESET_EARLY_EXPLORE:begin end // This alternate case is neither of the original early reset bins.')
e('CPU15_RESET_TIMER_EXPLORE_EMPTY_CHECKED','CPU15_RESET_TIMER_DRAIN_EMPTY_CHECKED')
out.mkdir(exist_ok=True)
tb=out/'cpu15_reset_timer_drain_empty_tb.sv';tb.write_text(s)
files=(base/'sources.f').read_text().splitlines()
(out/'sources.f').write_text('\n'.join(files[:-1]+[str(tb)])+'\n')
