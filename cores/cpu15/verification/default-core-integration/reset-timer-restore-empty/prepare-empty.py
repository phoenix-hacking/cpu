"""Exercise RESTORE warm reset after the ordinary and exploratory physical owners drained."""
from hashlib import sha256
from pathlib import Path
import sys
base,out=[Path(z).resolve() for z in sys.argv[1:]]
f=base/'cpu15_reset_timer_restore_tb.sv'
assert sha256(f.read_bytes()).hexdigest()=='fc4620584206d53a61486ca3ee475ab3bb1e530c72817369c4d9ea4a20c92752'
s=f.read_text()
def e(a,b):
 global s
 if s.count(a)!=1:raise ValueError(a)
 s=s.replace(a,b,1)
e('module cpu15_reset_timer_restore_tb #(', 'module cpu15_reset_timer_restore_empty_tb #(')
e('warm_reset&&runahead_debug.state==4&&canceled_prefetches==1&&!trigger_returned&&trigger_buffered,',
  """warm_reset&&runahead_debug.state==4&&canceled_prefetches==1&&trigger_returned&&provider_outstanding==0&&
        provider_accepted==provider_returned&&runahead_debug.adapter_occupancy==0&&runahead_debug.exploration_occupancy==0,""")
e('"CPU15_RESTORE_TIMER_PENDING","RESTORE did not coincide with a real eligible timer, warm request and retained trigger");',
  '"CPU15_RESTORE_TIMER_PENDING","RESTORE lacked a real eligible timer and warm request, or still had physical owners");')
e('check(core_reset&&trigger_returned==(profile==RESET_DRAIN_TRIGGER),','check(core_reset&&trigger_returned,')
e('check(!trigger_returned&&warm_reset&&response.rdata==7&&!response.error,',
  'check(!trigger_returned&&!warm_reset&&!reset_requested&&response.rdata==7&&!response.error,')
e('check(restore_seen&&cycles>restore_cycle&&timer_irq[7]&&dut.irq_pending,',
  'check(!restore_seen&&runahead_debug.state==3&&cancel_requested&&hold_prefetch&&prefetch_buffered,')
e('"CPU15_RESTORE_TIMER_TRIGGER_DRAIN","restored core did not keep the IRQ and warm hold while old trigger drained");',
  '"CPU15_RESTORE_TIMER_TRIGGER_DRAIN","original root did not genuinely drain in DRAIN before restore, with a second owner held");')
e('if(profile==RESET_AT_RESTORE)hold_prefetch=0;',
  'if(profile==RESET_AT_RESTORE)hold_trigger=0;')
e('    if(phase==0)begin\n      bit target;', '''    if(phase==0&&profile==RESET_AT_RESTORE&&trigger_returned&&cycles>=timer_response_cycle+90&&
        provider_outstanding==1&&runahead_debug.adapter_occupancy==1)hold_prefetch=0;
    if(phase==0)begin
      bit target;''')
e('check(trigger_buffered&&!trigger_returned,"CPU15_POLICY_RECOVERY_STIMULUS","reset target lacks the genuine held original trigger");', '''check(trigger_returned&&timer_response_cycle>0&&provider_outstanding==0&&provider_accepted==provider_returned&&
          runahead_debug.adapter_occupancy==0&&runahead_debug.exploration_occupancy==0,
          "CPU15_POLICY_RECOVERY_STIMULUS","warm reset was not offered at actual RESTORE with no retained physical owner");''')
e('local_reset_cycle>timer_response_cycle&&timer_response_cycle>restore_cycle',
  'local_reset_cycle>restore_cycle&&restore_cycle>timer_response_cycle')
e('"CPU15_RESET_TIMER_TRIGGER_FINAL_ORDER","timer/trigger, restoration, and reset acknowledgment were not ordered");',
  '"CPU15_RESET_TIMER_TRIGGER_FINAL_ORDER","original trigger, restore, and local reset were not ordered");')
e('CPU15_RESET_TIMER_RESTORE_CHECKED width=%0d seed=%0d later_trigger=',
  'CPU15_RESET_TIMER_RESTORE_EMPTY_CHECKED width=%0d seed=%0d drained_trigger=')
out.mkdir(exist_ok=True)
tb=out/'cpu15_reset_timer_restore_empty_tb.sv';tb.write_text(s)
files=(base/'sources.f').read_text().splitlines()
(out/'sources.f').write_text('\n'.join(files[:-1]+[str(tb)])+'\n')
