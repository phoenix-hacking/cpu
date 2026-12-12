"""Compose real RESTORE-state warm reset with a held machine timer."""
from hashlib import sha256
from pathlib import Path
import sys
base,out=[Path(x).resolve() for x in sys.argv[1:]]
src=base/'cpu15_reset_timer_trigger_tb.sv'
assert sha256(src.read_bytes()).hexdigest()=='b06bb67bb291350afee87784ecc36ba36784cd5f4163ccc5253eea7ec0800c21'
s=src.read_text()
def e(old,new):
 global s
 if s.count(old)!=1:raise ValueError(old)
 s=s.replace(old,new,1)
e('module cpu15_reset_timer_trigger_tb #(', 'module cpu15_reset_timer_restore_tb #(')
e("      restore_seen=1;restore_cycle=cycles;restores++;coverage.note(11);",'''      check(timer_irq[7]&&dut.irq_pending&&csrs.mstatus[3]&&csrs.mie[7]&&csrs.mtvec==HANDLER&&
        warm_reset&&runahead_debug.state==4&&canceled_prefetches==1&&!trigger_returned&&trigger_buffered,
        "CPU15_RESTORE_TIMER_PENDING","RESTORE did not coincide with a real eligible timer, warm request and retained trigger");
      restore_seen=1;restore_cycle=cycles;restores++;coverage.note(11);''')
e('      end else check(restore_seen,"CPU15_POLICY_RECOVERY_TRIGGER_RESPONSE","original trigger returned before its required post-restore delay");',
  '''      end else begin
        check(restore_seen&&cycles>restore_cycle&&timer_irq[7]&&dut.irq_pending,
          "CPU15_RESTORE_TIMER_TRIGGER_DRAIN","restored core did not keep the IRQ and warm hold while old trigger drained");
        timer_response_cycle=cycles;
      end''')
e('        cancel_requested=1;reset_requested=1;warm_reset=1;warm_cycle=cycles;phase=1;',
  '        cancel_requested=1;reset_requested=1;warm_reset=1;timer_irq[7]=1;warm_cycle=cycles;phase=1;')
e('for(profile=RESET_DRAIN_TRIGGER;profile<=RESET_DRAIN_TRIGGER;profile++)',
  'for(profile=RESET_AT_RESTORE;profile<=RESET_AT_RESTORE;profile++)')
e('local_reset_cycle>restore_cycle&&restore_cycle>timer_response_cycle',
  'local_reset_cycle>timer_response_cycle&&timer_response_cycle>restore_cycle')
e('drain_trigger_returns==1&&drain_trigger_acks==1','drain_trigger_returns==0&&drain_trigger_acks==0')
e('CPU15_RESET_TIMER_TRIGGER_CHECKED width=%0d seed=%0d trigger_with_pending=',
  'CPU15_RESET_TIMER_RESTORE_CHECKED width=%0d seed=%0d later_trigger=')
out.mkdir(exist_ok=True)
tb=out/'cpu15_reset_timer_restore_tb.sv';tb.write_text(s)
files=(base/'sources.f').read_text().splitlines()
(out/'sources.f').write_text('\n'.join(files[:-1]+[str(tb)])+'\n')
