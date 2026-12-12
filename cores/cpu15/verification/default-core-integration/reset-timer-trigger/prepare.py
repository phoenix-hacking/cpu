"""Prepare an actual DRAIN timer+trigger+warm-reset case from the archived reset oracle."""
from hashlib import sha256
from pathlib import Path
import json, sys

root, out = (Path(a).resolve() for a in sys.argv[1:])
base = root / 'cores/cpu15/verification/policy-recovery'
p = base / 'cpu15_policy_recovery_tb.sv'
s = p.read_text()
assert sha256(p.read_bytes()).hexdigest() == '23d4d16a0834920caf2737ddd31be1b32d0c29bb8a51bdfb4bd6585b16805a7f'
def edit(a,b):
    global s
    if s.count(a) != 1:
        raise ValueError(a)
    s = s.replace(a,b,1)

edit('module cpu15_policy_recovery_tb;', 'module cpu15_reset_timer_trigger_tb #(parameter int WIDTH=6);')
edit('localparam int WIDTH=6,ENTRIES=16,PROFILES=6;', 'localparam int ENTRIES=16,PROFILES=1;')
edit('  bit clk,rst_n,active,done,failed,trace_enabled;', '''  bit clk,rst_n,active,done,failed,trace_enabled;
  logic [11:0] timer_irq;
  longint unsigned timer_response_cycle, local_reset_cycle;
  localparam logic [63:0] HANDLER=BASE+64'h380;''')
edit(".irq_i(12'b0)", '.irq_i(timer_irq)')
edit("    emit(32'h00004517,pc);", '''    emit(32'h00004517,pc); // Keep x10 data-base AUIPC at BASE.
    emit(32'h00000e17,pc); // x28=BASE+4
    emit(ref_i(892,28,0,28),pc); // x28=HANDLER
    emit(ref_i(128,0,0,29),pc);
    emit({12'h304,5'd29,3'b001,5'b0,7'h73},pc); // csrw mie,x29
    emit({12'h305,5'd28,3'b001,5'b0,7'h73},pc); // csrw mtvec,x28
    emit({12'h300,5'd8,3'b110,5'b0,7'h73},pc);  // csrsi mstatus,8''')
edit("    finish_pc=pc;emit(32'h00100073,pc);","    finish_pc=pc;emit(32'h00100073,pc);\n    pc=HANDLER;emit(32'h30200073,pc);")
edit("cycles++;time_value++;model.tick(time_value,12'b0);","cycles++;time_value++;model.tick(time_value,timer_irq);")
edit("        drain_trigger_returns++;coverage.note(28);",'''        check(timer_irq[7]&&dut.irq_pending&&csrs.mstatus[3]&&csrs.mie[7]&&csrs.mtvec==HANDLER,
          "CPU15_RESET_TIMER_TRIGGER_NOT_PENDING","held machine timer was not eligible at the real DRAIN response");
        timer_response_cycle=cycles;
        drain_trigger_returns++;coverage.note(28);''')
edit("      local_reset_seen=1;coverage.note(13);",'''      check(timer_irq[7]&&timer_response_cycle>0&&cycles>timer_response_cycle,
        "CPU15_RESET_TIMER_TRIGGER_DRAIN_ORDER","local reset occurred without the pending timer and prior physical return");
      local_reset_cycle=cycles;
      local_reset_seen=1;coverage.note(13);''')
edit("    if(reset_sample)begin\n      check(policy_debug.label",'''    if(reset_sample)begin
      check(!csrs.mstatus[3]&&!csrs.mie[7]&&csrs.mtvec==0&&csrs.mepc==0&&csrs.mcause==0,
        "CPU15_RESET_TIMER_TRIGGER_TRAP_STATE","warm reset retained an enabled IRQ or old trap CSRs");
      check(policy_debug.label''')
edit("        if(cycles>=warm_cycle+3)hold_trigger=0;",'''        if(cycles>=warm_cycle+3)begin hold_trigger=0;timer_irq[7]=1;end''')
edit("    phase=0;next_external_id=0;reset_target_state=-1;done=0;",'''    phase=0;next_external_id=0;reset_target_state=-1;done=0;
    timer_irq=0;timer_response_cycle=0;local_reset_cycle=0;''')
edit("    for(profile=0;profile<PROFILES;profile++)begin", "    for(profile=RESET_DRAIN_TRIGGER;profile<=RESET_DRAIN_TRIGGER;profile++)begin")
edit("check(before_reset_records==14", "check(before_reset_records==20")
edit("phase=3;warm_reset=0;hold_trigger=0;hold_prefetch=0;",'''check(timer_irq[7]&&local_reset_cycle>restore_cycle&&restore_cycle>timer_response_cycle,
        "CPU15_RESET_TIMER_TRIGGER_FINAL_ORDER","timer/trigger, restoration, and reset acknowledgment were not ordered");
      phase=3;warm_reset=0;hold_trigger=0;hold_prefetch=0;timer_irq=0;''')
edit("check(after_reset_records==39&&architectural_records==53", "check(after_reset_records==45&&architectural_records==65")
edit("      active=0;\n    end",'''      $display("CPU15_RESET_TIMER_TRIGGER_CHECKED width=%0d seed=%0d trigger_with_pending=%0d restore=%0d local_reset=%0d records=%0d stale=%0d",
        WIDTH,seed,timer_response_cycle,restore_cycle,local_reset_cycle,architectural_records,reset_debug.stale);
      active=0;
    end''')
edit('coverage.note(31);check(coverage.hits()==RECOVERY_POINTS,"CPU15_POLICY_RECOVERY_COVERAGE","missing an observed recovery event");',
     'coverage.note(31); // This delta intentionally executes only DRAIN.')
out.mkdir(parents=True, exist_ok=True)
tb = out/'cpu15_reset_timer_trigger_tb.sv'
tb.write_text(s)
sources = json.loads((base/'sources.json').read_text())['builds']['runahead-reset']['sources']
(out/'sources.f').write_text('\n'.join(sources[:-1]+[str(tb)])+'\n')
