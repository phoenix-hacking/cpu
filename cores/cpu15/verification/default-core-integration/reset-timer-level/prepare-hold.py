"""Extend the verified timer/reset scenario to keep the timer asserted through software rearm."""
from hashlib import sha256
from pathlib import Path
import sys
parent, out = [Path(a).resolve() for a in sys.argv[1:]]
tb = parent/'cpu15_reset_timer_trigger_tb.sv'
src = tb.read_text()
assert sha256(tb.read_bytes()).hexdigest()=='ad3ce2b7f08ba1372332e9cb26ca7477cfd8c51dd84ca73f9e76241ac1e076b8'

def add(a,b):
    global src
    if src.count(a)!=1: raise ValueError(a)
    src=src.replace(a,b,1)

add('  longint unsigned timer_response_cycle, local_reset_cycle;',
'''  longint unsigned timer_response_cycle, local_reset_cycle, restart_irq_cycle, rearm_cycle;
  int restart_irq_count, restart_mret_count;''')
add('timer_irq=0;timer_response_cycle=0;local_reset_cycle=0;',
    'timer_irq=0;timer_response_cycle=0;local_reset_cycle=0;restart_irq_cycle=0;rearm_cycle=0;restart_irq_count=0;restart_mret_count=0;')
add('phase=3;warm_reset=0;hold_trigger=0;hold_prefetch=0;timer_irq=0;',
    'phase=3;warm_reset=0;hold_trigger=0;hold_prefetch=0;')
add('      if(retired[n].trap)begin\n        check(phase>=3',
'''      if(phase>=3&&retired[n].pc==BASE+64'd24&&!retired[n].trap)begin
        check(timer_irq[7]&&restart_irq_count==0&&rearm_cycle==0,
          "CPU15_RESET_REARM_CSR","software rearm did not retire once with the external timer level held");
        rearm_cycle=cycles;
      end
      if(retired[n].interrupt_taken)begin
        check(phase==3&&timer_irq[7]&&warm_completion_seen&&restart_irq_count==0&&rearm_cycle>local_reset_cycle&&
          retired[n].pc==BASE+64'd28&&retired[n].next_pc==HANDLER&&retired[n].cause==64'h8000000000000007,
          "CPU15_RESET_REARM_PRECISE_IRQ","held-level timer did not trap exactly once after software rearm at the next instruction");
        restart_irq_count++;restart_irq_cycle=cycles;
      end
      if(retired[n].pc==HANDLER&&!retired[n].trap)begin
        check(restart_irq_count==1&&!timer_irq[7]&&retired[n].insn==32'h30200073&&retired[n].next_pc==BASE+64'd28,
          "CPU15_RESET_REARM_MRET","trap return did not resume the precise post-rearm program counter");
        restart_mret_count++;
      end
      if(retired[n].trap&&!retired[n].interrupt_taken)begin
        check(phase>=3''')
add('  always @(negedge clk)if(rst_n&&active)begin', '''  always @(negedge clk)if(rst_n&&active)begin
    if(restart_irq_count==1)timer_irq=0;''')
add('check(after_reset_records==45&&architectural_records==65', 'check(after_reset_records==47&&architectural_records==67')
add('      $display("CPU15_RESET_TIMER_TRIGGER_CHECKED', '''      check(restart_irq_count==1&&restart_mret_count==1&&rearm_cycle>local_reset_cycle&&restart_irq_cycle>=rearm_cycle,
        "CPU15_RESET_REARM_COVERAGE","missing precise timer delivery and MRET after software rearm");
      $display("CPU15_RESET_TIMER_LEVEL_CHECKED width=%0d seed=%0d rearm=%0d irq=%0d mret_count=%0d",
        WIDTH,seed,rearm_cycle,restart_irq_cycle,restart_mret_count);
      $display("CPU15_RESET_TIMER_TRIGGER_CHECKED''')
out.mkdir(exist_ok=True)
new=out/tb.name
new.write_text(src)
files=(parent/'sources.f').read_text().splitlines()
assert Path(files[-1])==tb
(out/'sources.f').write_text('\n'.join(files[:-1]+[str(new)])+'\n')
