`timescale 1ns/1ps
// Complete CSR trap-cause/delegation product. The full-core companion checks
// instruction legality, real FP state and selected nested trap/return paths.
module cpu05_backlog3_privilege_tb;
  import cpu05_pkg::*;
  bit clk;
  initial begin clk=0;forever #5 clk=~clk;end
  logic rst_n;
  logic[11:0] irq,addr;
  logic read_en,write_en,commit,illegal;
  logic[63:0] wdata,rdata,trap_pc,trap_cause,trap_value,trap_target,return_target,irq_cause;
  logic trap,trap_irq,mret,sret,irq_pending,wake;
  csr_state_t state;
  int checks,cells;
  bit corrupt_target,corrupt_stack;
  cpu05_csr dut(.clk_i(clk),.rst_ni(rst_n),.irq_i(irq),.time_i(64'd0),
    .addr_i(addr),.read_i(read_en),.write_i(write_en),.commit_i(commit),.wdata_i(wdata),
    .write_op_i(2'b01),.write_source_seip_i(1'b0),.rdata_o(rdata),.illegal_o(illegal),
    .retire_count_i(2'd0),.fp_dirty_i(1'b0),.fp_flags_i(5'd0),
    .trap_i(trap),.trap_interrupt_i(trap_irq),.trap_pc_i(trap_pc),.trap_cause_i(trap_cause),
    .trap_value_i(trap_value),.mret_i(mret),.sret_i(sret),.trap_target_o(trap_target),
    .return_target_o(return_target),.interrupt_pending_o(irq_pending),.wake_o(wake),
    .interrupt_cause_o(irq_cause),.state_o(state));
  task automatic check(input bit ok,input string name);
    checks++;if(!ok)$fatal(1,"CPU05_B3_PRIVILEGE %s",name);
  endtask
  task automatic store(input logic[11:0] number,input logic[63:0] value);
    @(negedge clk);addr=number;wdata=value;read_en=1;write_en=1;commit=1;
    #1;check(!illegal,"configuration CSR legality");
    @(negedge clk);read_en=0;write_en=0;commit=0;
  endtask
  task automatic enter(input int origin,delegation,mie,sie,vector_mode,input bit is_irq,input int source);
    @(negedge clk);rst_n=0;irq=0;addr=0;read_en=0;write_en=0;commit=0;wdata=0;
    trap=0;trap_irq=0;mret=0;sret=0;trap_pc=0;trap_cause=0;trap_value=0;
    repeat(2)@(negedge clk);rst_n=1;
    store('h305,64'h1000|64'(vector_mode));store('h105,64'h2000|64'(vector_mode));
    store('h302,delegation!=0?64'hffffffffffffffff:0);
    store('h303,delegation!=0?64'hffffffffffffffff:0);
    store('h304,is_irq?64'd1<<source:0);
    store('h341,64'h3000);
    store('h300,(64'(origin)<<11)|(64'(mie)<<7)|(64'(mie)<<3)|(64'(sie)<<5)|(64'(sie)<<1));
    @(negedge clk);mret=1;@(negedge clk);mret=0;
    check(state.privilege==2'(origin)&&state.mstatus[3]==1'(mie)&&state.mstatus[1]==1'(sie),"legal initial mode entry");
    check(state.medeleg==(delegation!=0?64'hb3ff:0)&&state.mideleg==(delegation!=0?64'h222:0),"delegation WARL masks");
  endtask
  task automatic one_trap(input int origin,delegation,cause,mie,sie,vector_mode,input bit interrupt_case);
    bit delegated,enabled;int destination;logic[63:0] target,observed_target,saved_status;
    enter(origin,delegation,mie,sie,vector_mode,interrupt_case,cause);
    delegated=(origin!=3)&&(delegation!=0)&&
      (interrupt_case?((64'h222>>cause)&1)!=0:((64'hb3ff>>cause)&1)!=0);
    destination=delegated?1:3;
    if(interrupt_case)begin
      irq=12'(1<<cause);#1;
      enabled=(delegation!=0&&((64'h222>>cause)&1)!=0)?
        (origin==0||(origin==1&&sie!=0)):(origin!=3||mie!=0);
      check(wake&&irq_pending==enabled&&(!enabled||irq_cause==64'(cause)),"interrupt destination enable");
      if(!enabled)begin
        $display("B3_PRIV_CELL group=irq key=%0d/%0d/%0d/%0d/%0d/%0d",origin,delegation,cause,mie,sie,vector_mode);
        cells++;return;
      end
    end
    @(negedge clk);trap_cause=64'(cause);trap_pc=64'h3456;trap_value=64'h123456789abcdef0;
    trap_irq=interrupt_case;#1;
    target=(destination==1?64'h2000:64'h1000)+64'(interrupt_case?4*cause*vector_mode:0);
    observed_target=trap_target;if(corrupt_target&&destination==1)observed_target^=4;
    check(observed_target==target,"trap target independently derived");
    trap=1;@(negedge clk);trap=0;irq=0;
    saved_status=state.mstatus;if(corrupt_stack)saved_status^=destination==1?64'h20:64'h80;
    check(state.privilege==2'(destination),"trap destination privilege");
    if(destination==1)begin
      check(state.sepc==64'h3456&&state.scause==((interrupt_case?64'h8000000000000000:0)|64'(cause))&&state.stval==trap_value,"supervisor trap record");
      check(saved_status[1]==0&&saved_status[5]==1'(sie)&&saved_status[8]==(origin==1)&&saved_status[3]==1'(mie),"supervisor enable stack");
      sret=1;
    end else begin
      check(state.mepc==64'h3456&&state.mcause==((interrupt_case?64'h8000000000000000:0)|64'(cause))&&state.mtval==trap_value,"machine trap record");
      check(saved_status[3]==0&&saved_status[7]==1'(mie)&&saved_status[12:11]==2'(origin)&&saved_status[1]==1'(sie),"machine enable stack");
      mret=1;
    end
    #1;check(return_target==64'h3456,"return address");
    @(negedge clk);mret=0;sret=0;
    check(state.privilege==2'(origin)&&state.mstatus[3]==1'(mie)&&state.mstatus[1]==1'(sie),"return privilege and enable state");
    if(destination==1)check(state.mstatus[5]&&!state.mstatus[8],"supervisor return stack clear");
    else check(state.mstatus[7]&&state.mstatus[12:11]==0,"machine return stack clear");
    if(interrupt_case)$display("B3_PRIV_CELL group=irq key=%0d/%0d/%0d/%0d/%0d/%0d",origin,delegation,cause,mie,sie,vector_mode);
    else $display("B3_PRIV_CELL group=sync key=%0d/%0d/%0d/%0d/%0d/%0d",origin,delegation,cause,mie,sie,vector_mode);
    cells++;
  endtask
  initial begin
    int cause,origin;
    rst_n=0;irq=0;addr=0;read_en=0;write_en=0;commit=0;wdata=0;trap=0;trap_irq=0;
    mret=0;sret=0;trap_pc=0;trap_cause=0;trap_value=0;checks=0;cells=0;
    corrupt_target=$test$plusargs("CORRUPT_TARGET");corrupt_stack=$test$plusargs("CORRUPT_STACK");
    for(int mode=0;mode<3;mode++)for(int delegation=0;delegation<2;delegation++)
      for(int c=0;c<14;c++)for(int mie=0;mie<2;mie++)for(int sie=0;sie<2;sie++)for(int vector_mode=0;vector_mode<2;vector_mode++)begin
        origin=mode==2?3:mode;
        case(c)0:cause=0;1:cause=1;2:cause=2;3:cause=3;4:cause=4;5:cause=5;6:cause=6;7:cause=7;
          8:cause=8;9:cause=9;10:cause=11;11:cause=12;12:cause=13;default:cause=15;endcase
        if(!((cause inside {8,9,11})&&cause!=8+origin)&&!(origin==3&&cause==12))
          one_trap(origin,delegation,cause,mie,sie,vector_mode,0);
      end
    for(int mode=0;mode<3;mode++)for(int delegation=0;delegation<2;delegation++)
      for(int c=0;c<6;c++)for(int mie=0;mie<2;mie++)for(int sie=0;sie<2;sie++)for(int vector_mode=0;vector_mode<2;vector_mode++)begin
        origin=mode==2?3:mode;cause=2*c+1;
        one_trap(origin,delegation,cause,mie,sie,vector_mode,1);
      end
    $display("CPU05_B3_PRIVILEGE_PASS cells=%0d checks=%0d",cells,checks);$finish;
  end
endmodule
