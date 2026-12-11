from pathlib import Path
from hashlib import sha256
import subprocess
import sys

d=Path(sys.argv[1]).resolve()
d.mkdir(parents=True,exist_ok=True)
a=Path(__file__).resolve().parent.parent/'policy-trigger'
baseline=d/'baseline'
subprocess.run([sys.executable,str(a/'prepare.py'),str(baseline)],check=True)
tb=baseline/'cpu15_policy_trigger_tb.sv'
assert sha256(tb.read_bytes()).hexdigest()=='f7a4efac6a52b45ae5277302174b9314be26818cc3adc7bffae0a9622dd0913c', 'Unexpected base trigger fixture'
src=tb.read_text()
def add(old,new):
    global src
    assert src.count(old)==1,old
    src=src.replace(old,new,1)
add('module cpu15_policy_trigger_tb','module cpu15_policy_trigger_irq_tb')
add("  localparam logic[63:0] LOAD_PC=",'''  localparam logic[63:0] IRQ_HANDLER=BASE+64'h300;
  logic [11:0] test_irq;
  longint unsigned irq_raise_cycle, irq_taken_cycle;
  int irq_count;
  localparam logic[63:0] LOAD_PC=''')
add(".irq_i(12'b0)",".irq_i(test_irq)")
add("    cursor=BASE;\n    emit(32'h00004517,cursor);",'''    cursor=BASE;
    emit(32'h00000e17,cursor);                         // auipc x28,0
    emit(ref_i(768,28,0,28),cursor);                // x28 = IRQ_HANDLER
    emit({12'h305,5'd28,3'b001,5'b0,7'h73},cursor);    // csrw mtvec,x28
    emit(ref_i(128,0,0,28),cursor);
    emit({12'h304,5'd28,3'b001,5'b0,7'h73},cursor);    // csrw mie,x28
    emit({12'h300,5'd8,3'b110,5'b0,7'h73},cursor);     // csrsi mstatus,8
    emit(32'h00004517,cursor);''')
# The initial AUIPC now follows six complete instructions, so subtract 24
# to leave the preexisting shared-data bases unchanged.
add("    emit(32'h00004517,cursor);\n    emit(ref_i(64,10,0,11),cursor);",'''    emit(32'h00004517,cursor);
    emit(ref_i(-24,10,0,10),cursor);
    emit(ref_i(64,10,0,11),cursor);''')
add("    finish_pc=cursor;emit(32'h00100073,cursor);",'''    finish_pc=cursor;emit(32'h00100073,cursor);
    cursor=IRQ_HANDLER;
    emit(32'h30200073,cursor); // Exactly one MRET after each accepted timer interrupt.''')
add("model.tick(time_value,12'b0);","model.tick(time_value,test_irq);")
# A visible timer cancel terminates EXPLORE on the physical response edge;
# its registered trigger notification therefore arrives while draining.
add("int'(runahead_debug.state)==matrix_state&&case_cycles==matrix_physical_cycle+1",
    "int'(runahead_debug.state)==((matrix_state==2)?3:matrix_state)&&case_cycles==matrix_physical_cycle+1")
add("int'(matrix_notification_state)==matrix_state,",
    "int'(matrix_notification_state)==((matrix_state==2)?3:matrix_state),")

start=src.index('      if(case_id==0)baseline_trace.push_back(retired[n]);')
end=src.index('      if(trace_enabled)',start)
src=src[:start]+'''      if(retired[n].interrupt_taken)begin
        check(irq_count==0&&test_irq[7]&&irq_raise_cycle!=0&&restore_seen&&!barrier_sample&&
          retired[n].pc==TRIGGER_PC&&retired[n].next_pc==IRQ_HANDLER&&
          retired[n].cause==64'h8000000000000007,
          "CPU15_TRIGGER_IRQ_ORDER","interrupt retired before restoration or at the wrong precise boundary");
        irq_taken_cycle=case_cycles;irq_count++;
      end
'''+src[end:]
add("if(retired[n].pc==TRIGGER_PC&&runahead_enable)","if(retired[n].pc==TRIGGER_PC&&runahead_enable&&!retired[n].interrupt_taken)")
add("if(retired[n].trap)begin\n        check(retired[n].pc==finish_pc","if(retired[n].trap&&!retired[n].interrupt_taken)begin\n        check(retired[n].pc==finish_pc")
add("""      if(matrix_physical_cycle!=0)begin hold_trigger=0;matrix_offer=0;end""","""      if(matrix_physical_cycle!=0)begin hold_trigger=0;matrix_offer=0;end
      if(irq_raise_cycle==0&&matrix_wait_start!=0&&(matrix_offer||(matrix_state==4&&runahead_debug.state==4)))begin
        test_irq[7]=1;irq_raise_cycle=case_cycles+1;
      end
      if(irq_count!=0)test_irq[7]=0;""")
add("    done=0;time_value=0;","    test_irq=0;irq_raise_cycle=0;irq_taken_cycle=0;irq_count=0;\n    done=0;time_value=0;")
add("    check(case_records==61&&case_stores==11&&authorized_stores.num()==0,",'''    check(irq_count==1&&irq_raise_cycle==matrix_physical_cycle&&irq_taken_cycle>restore_cycle,
      "CPU15_TRIGGER_IRQ_COINCIDENCE","did not drive timer pending on the physical return edge and take it after restoration");
    check(case_records==70&&case_stores==11&&authorized_stores.num()==0,''')
add('''    for(int which=0;which<CASES;which++)run_case(which);
    check(!failed&&completed_cases==CASES&&coverage.hits()==REQUIRED_POINTS,
      "CPU15_TRIGGER_COVERAGE","an independently checked functional bin was not observed");''','''    for(int which=8;which<12;which++)run_case(which);
    check(!failed&&completed_cases==4,
      "CPU15_TRIGGER_IRQ_COVERAGE","missing independently checked IRQ coincidence case");''')
add('''        $display("CPU15_TRIGGER_MATRIX''','''        $display("CPU15_TRIGGER_IRQ matrix_case=%0d irq_raise=%0d trigger_physical=%0d restore=%0d irq_taken=%0d",
          which,irq_raise_cycle,matrix_physical_cycle,restore_cycle,irq_taken_cycle);
        $display("CPU15_TRIGGER_MATRIX''')
src=src.replace('architectural_records,trace_comparisons,physical_reads','architectural_records,physical_reads')
start=src.index('    $display("CPU15_TRIGGER_PASS')
end=src.index('    $finish;',start)
src=src[:start]+'''    $display("CPU15_TRIGGER_IRQ_PASS cases=%0d width=%0d seed=%0d checks=%0d architectural_records=%0d coherent_stores=%0d",
      completed_cases,WIDTH,seed,checks,architectural_records,coherent_stores);
'''+src[end:]
(d/'cpu15_policy_trigger_irq_tb.sv').write_text(src)
ls=(baseline/'policy-trigger-sources.f').read_text().splitlines()[:-1]
(d/'sources.f').write_text('\n'.join(ls+[str((d/'cpu15_policy_trigger_irq_tb.sv').resolve())])+'\n')
