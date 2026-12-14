#!/usr/bin/env python3
"""Generate reviewed test-only core-fixture copies; production RTL is unchanged."""
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];OUT=ROOT/'cores/cpu05/verification/backlog5'
def sources():
 source=(ROOT/'cores/cpu05/tb/cpu05_ref_pkg.sv').read_text()
 old='''      string k;k=key(i,a,b,c,x,frm);
      if(!cases_by_key.exists(k))$fatal(1,"FP operation outside independently checked corpus: %s",k);
      return cases_by_key[k];'''
 new='''      // The independently implemented SV arithmetic accepts every operand.
      // The retained historical corpus constructor is additional provenance;
      // no cases_by_key value participates in this lookup.
      return golden_fp_t'(cpu05_fp_reference_pkg::reference(i,a,b,c,x,frm));'''
 if source.count(old)!=1:raise ValueError('unreviewed original FP lookup')
 reference=source.replace(old,new)
 bench=(ROOT/'cores/cpu05/verification/backlog3/cpu05_backlog3_core_tb.sv').read_text().split('  task automatic handler')[0]
 bench=bench.replace('cpu05_backlog3_core_tb','cpu05_backlog5_core_tb').replace('CPU05_B3','CPU05_B5')
 bench=bench.replace('if(corrupt_fp && family==0 && fs_case!=0 && operation_case==0 && retired.pc==target_pc)\n          observation.fflags=0;',
    'if(corrupt_fp && retired.pc==target_pc) observation.fflags^=1;')
 bench+=r'''
  initial begin
    int file,n,raw_op,precision,ac,bc,cc,expected_flag,dynamic_select;
    bit[31:0] encoded;
    bit[63:0] av,bv,cv,iv,unused_value;
    bit[4:0] unused_flags;
    bit unused_integer,unused_illegal;
    bit[2:0] rounding;
    string line,key,opname,matrix;
    rst_n=0;case_active=0;case_done=0;time_value=0;irq_lines=0;
    tests=0;events=0;bus_checks=0;seed=1;max_delay=0;
    corrupt_fp=$test$plusargs("CORRUPT_CORE_FP");corrupt_privilege=0;irq_source=0;
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));random_state=seed;
    golden=new();matrix="cores/cpu05/verification/backlog5/fp-witnesses.hex";
    file=$fopen(matrix,"r");if(file==0)$fatal(1,"missing FP core witness inputs");
    while($fgets(line,file)!=0)begin
      n=$sscanf(line,"%s %h %h %h %h %h %h %h %h %h %h",key,encoded,av,bv,cv,iv,rounding,
        unused_value,unused_flags,unused_integer,unused_illegal);
      if(n!=11)$fatal(1,"malformed FP core witness");
      family=99;prepare();program_data.enable_fp();csr_literal(3,64'(rounding)<<5);
      program_data.float_literal(1,av);program_data.float_literal(2,bv);program_data.float_literal(3,cv);
      program_data.literal(1,iv);
      // Register allocation changes only operand/destination fields. FCVT's
      // rs2 subtype field remains untouched; FMA uses actual f3 as its addend.
      raw_op=int'(encoded[31:27]);encoded[11:7]=5'd4;encoded[19:15]=5'd1;
      if(encoded[6:0]!=7'h53)begin encoded[24:20]=5'd2;encoded[31:27]=5'd3;end
      else if(raw_op inside {0,1,2,3,4,5,20})encoded[24:20]=5'd2;
      dynamic_select=tests%2;
      if((encoded[6:0]!=7'h53||raw_op inside {0,1,2,3,8,11,24,26})&&dynamic_select!=0)
        encoded[14:12]=7;
      target_pc=program_data.cursor;program_data.emit(encoded);
      program_data.emit(csr(1,0,2,8));program_data.emit(csr(3,0,2,9));
      program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);
      execute_program();
      $display("B5_CORE_FP_CELL key=%s delay=%0d dynamic=%0d",key,max_delay,dynamic_select);
    end
    $fclose(file);
    if(tests!=12302)$fatal(1,"incomplete FP core semantic matrix: %0d",tests);
    $display("CPU05_B5_CORE_FP_PASS cells=%0d retirements=%0d bus_checks=%0d seed=%0d delay=%0d",tests,events,bus_checks,seed,max_delay);
    $finish;
  end
endmodule
'''
 return{'cpu05_ref_pkg.sv':reference,'cpu05_backlog5_core_tb.sv':bench}
def main():
 OUT.mkdir(parents=True,exist_ok=True)
 for name,data in sources().items():(OUT/name).write_text(data)
if __name__=='__main__':main()
