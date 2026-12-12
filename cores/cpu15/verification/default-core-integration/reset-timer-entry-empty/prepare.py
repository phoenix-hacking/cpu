"""Build the later-ENTRY warm/timer fixture with a real already-returned trigger."""
from hashlib import sha256
from pathlib import Path
import sys
base,out=map(Path,sys.argv[1:]);base=base.resolve();out=out.resolve()
f=base/'cpu15_reset_timer_entry_explore_tb.sv'
assert sha256(f.read_bytes()).hexdigest()=='02ea9392c865c81de15ba8894e86484ca39ed113305265e582a2bc66447b7ac5'
s=f.read_text()
def e(a,b):
 global s
 assert s.count(a)==1,a
 s=s.replace(a,b,1)
e('module cpu15_reset_timer_entry_explore_tb #(', 'module cpu15_reset_timer_entry_empty_tb #(')
e('localparam int ENTRIES=16,PROFILES=2;', 'localparam int ENTRIES=16,PROFILES=1;')
e('trigger_buffered&&!trigger_returned&&runahead_debug.exploration_occupancy==0,\n        "CPU15_EARLY_RESET_TIMER_INPUT","reset edge lacked a pending timer and real held ordinary trigger");',
  '''trigger_returned&&runahead_debug.trigger_return&&provider_outstanding==0&&
        provider_accepted==provider_returned&&runahead_debug.adapter_occupancy==0&&runahead_debug.exploration_occupancy==0,
        "CPU15_ENTRY_EMPTY_RESET_TIMER_INPUT","later ENTRY lacks eligible timer, registered trigger completion or zero ownership");''')
e('check(!ack_seen&&prefetch_admissions==0&&pseudos==0,','check(capture_seen&&!ack_seen&&prefetch_admissions==0&&pseudos==0,')
e('check(core_reset&&trigger_returned==(profile==RESET_DRAIN_TRIGGER),','check(core_reset&&trigger_returned,')
e('warm_reset&&runahead_debug.state==4&&canceled_prefetches==0&&!trigger_returned&&trigger_buffered,',
  'warm_reset&&runahead_debug.state==4&&canceled_prefetches==0&&trigger_returned&&provider_outstanding==0,')
e('eligible timer and original trigger were not retained through early reset restoration',
  'early restoration lost the eligible timer or resurrected the drained trigger')
e('check(!trigger_returned&&warm_reset&&response.rdata==7&&!response.error,',
  'check(!trigger_returned&&!warm_reset&&response.rdata==7&&!response.error,')
e('check(restore_seen&&cycles>restore_cycle&&timer_irq[7]&&dut.irq_pending,',
  'check(!restore_seen&&!reset_requested&&runahead_debug.state==1&&!runahead_debug.acknowledged,')
e('restored core did not keep the IRQ and warm hold while old trigger drained',
  'real trigger did not return in ENTRY before checkpoint acknowledgement and warm reset')
e('    if(phase==0)begin\n      bit target;', '''    if(phase==0&&!trigger_returned&&runahead_debug.state==1&&trigger_buffered)hold_trigger=0;
    if(phase==0)begin
      bit target;''')
e('RESET_ENTRY:target=runahead_debug.state==1&&!capture_seen;',
  'RESET_ENTRY:target=runahead_debug.state==1&&capture_seen&&trigger_returned&&!ack_seen;')
e('check(trigger_buffered&&!trigger_returned,"CPU15_POLICY_RECOVERY_STIMULUS","reset target lacks the genuine held original trigger");',
  '''check(trigger_returned&&timer_response_cycle==cycles&&runahead_debug.trigger_return&&
          provider_outstanding==0&&runahead_debug.adapter_occupancy==0&&runahead_debug.exploration_occupancy==0,
          "CPU15_POLICY_RECOVERY_STIMULUS","warm reset was not offered in zero-owner ENTRY after real root drainage");''')
e('profile<=RESET_EARLY_EXPLORE;profile++','profile<=RESET_ENTRY;profile++')
e('local_reset_cycle>timer_response_cycle&&timer_response_cycle>restore_cycle',
  'local_reset_cycle>restore_cycle&&restore_cycle>timer_response_cycle')
e('CPU15_RESET_TIMER_EARLY_CHECKED width=%0d seed=%0d profile=%0d later_trigger=',
  'CPU15_RESET_TIMER_ENTRY_EMPTY_CHECKED width=%0d seed=%0d profile=%0d drained_trigger=')
tb=out/'cpu15_reset_timer_entry_empty_tb.sv';tb.write_text(s)
(out/'sources.f').write_text('\n'.join((base/'sources.f').read_text().splitlines()[:-1]+[str(tb)])+'\n')
