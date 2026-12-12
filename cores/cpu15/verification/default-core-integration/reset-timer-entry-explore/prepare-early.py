"""Compose warm reset and the machine timer at ENTRY and first EXPLORE."""
from hashlib import sha256
from pathlib import Path
import sys
base,out=[Path(x).resolve() for x in sys.argv[1:]]
src=base/'cpu15_reset_timer_restore_tb.sv'
assert sha256(src.read_bytes()).hexdigest()=='fc4620584206d53a61486ca3ee475ab3bb1e530c72817369c4d9ea4a20c92752'
s=src.read_text()
def e(a,b):
 global s
 if s.count(a)!=1:raise ValueError(a)
 s=s.replace(a,b,1)
e('module cpu15_reset_timer_restore_tb #(', 'module cpu15_reset_timer_entry_explore_tb #(')
e('localparam int ENTRIES=16,PROFILES=1;', 'localparam int ENTRIES=16,PROFILES=2;')
e('      if(profile==RESET_ENTRY)check(!ack_seen&&prefetch_admissions==0&&pseudos==0,','''      check(timer_irq[7]&&dut.irq_pending&&csrs.mstatus[3]&&csrs.mie[7]&&csrs.mtvec==HANDLER&&
        trigger_buffered&&!trigger_returned&&runahead_debug.exploration_occupancy==0,
        "CPU15_EARLY_RESET_TIMER_INPUT","reset edge lacked a pending timer and real held ordinary trigger");
      if(profile==RESET_ENTRY)check(!ack_seen&&prefetch_admissions==0&&pseudos==0,''')
e('warm_reset&&runahead_debug.state==4&&canceled_prefetches==1&&!trigger_returned&&trigger_buffered,',
  'warm_reset&&runahead_debug.state==4&&canceled_prefetches==0&&!trigger_returned&&trigger_buffered,')
e('"CPU15_RESTORE_TIMER_PENDING","RESTORE did not coincide with a real eligible timer, warm request and retained trigger");',
  '"CPU15_RESTORE_TIMER_PENDING","eligible timer and original trigger were not retained through early reset restoration");')
e('for(profile=RESET_AT_RESTORE;profile<=RESET_AT_RESTORE;profile++)',
  'for(profile=RESET_ENTRY;profile<=RESET_EARLY_EXPLORE;profile++)')
e('CPU15_RESET_TIMER_LEVEL_CHECKED width=%0d seed=%0d rearm=',
  'CPU15_RESET_TIMER_LEVEL_CHECKED width=%0d seed=%0d profile=%0d rearm=')
e('WIDTH,seed,rearm_cycle,restart_irq_cycle,restart_mret_count','WIDTH,seed,profile,rearm_cycle,restart_irq_cycle,restart_mret_count')
e('CPU15_RESET_TIMER_RESTORE_CHECKED width=%0d seed=%0d later_trigger=',
  'CPU15_RESET_TIMER_EARLY_CHECKED width=%0d seed=%0d profile=%0d later_trigger=')
e('WIDTH,seed,timer_response_cycle,restore_cycle,local_reset_cycle,architectural_records,reset_debug.stale',
  'WIDTH,seed,profile,timer_response_cycle,restore_cycle,local_reset_cycle,architectural_records,reset_debug.stale')
out.mkdir(exist_ok=True)
tb=out/'cpu15_reset_timer_entry_explore_tb.sv';tb.write_text(s)
files=(base/'sources.f').read_text().splitlines()
(out/'sources.f').write_text('\n'.join(files[:-1]+[str(tb)])+'\n')
