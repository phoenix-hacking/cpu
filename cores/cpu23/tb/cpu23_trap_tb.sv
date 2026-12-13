`timescale 1ns/1ps
module cpu23_trap_tb;
  import cpu05_pkg::*;
  bit clk,rst_n,trap,mret,sret,write_en,read_en,interrupt;
  logic [11:0] addr;
  logic [63:0] value,cause,readback,target,pc,irq_cause;
  logic illegal,irq,wake;
  csr_state_t state;
  int checks,vs,hs,m;
  always #5 clk=!clk;
  cpu23_hypervisor_csr dut(.tile_id_i(0),.clk_i(clk),.rst_ni(rst_n),.irq_i(0),.time_i(23),
    .addr_i(addr),.read_i(read_en),.write_i(write_en),.commit_i(write_en),.wdata_i(value),
    .write_op_i(1),.write_source_seip_i(0),.rdata_o(readback),.illegal_o(illegal),
    .retire_count_i(0),.fp_dirty_i(0),.vector_dirty_i(0),.fp_flags_i(0),
    .trap_i(trap),.trap_interrupt_i(interrupt),.trap_pc_i('h4200),.trap_cause_i(cause),
    .trap_value_i('h1234),.mret_i(mret),.sret_i(sret),.trap_target_o(target),
    .return_target_o(pc),.interrupt_pending_o(irq),.wake_o(wake),.interrupt_cause_o(irq_cause),
    .state_o(state));
  task automatic tick();@(negedge clk);endtask
  task automatic wr(bit [11:0] regno,bit [63:0] data);
    addr=regno;value=data;write_en=1;#1;if(illegal) $fatal(1,"CSR %h",addr);
    tick();write_en=0;
  endtask
  task automatic check_csr(bit [11:0] regno,bit [63:0] data,bit deny);
    addr=regno;read_en=1;#1;
    if(illegal!=deny || (!deny && readback!=data)) $fatal(1,"CSR %h got %h illegal %b",addr,readback,illegal);
    read_en=0;
  endtask
  initial begin
    for(int kind=0;kind<3;kind++) for(int stage=0;stage<2;stage++)
    for(int mode=0;mode<3;mode++) for(int u=0;u<2;u++) begin
      bit to_vs;
      rst_n=0;tick();rst_n=1;
      cause=(stage==0 ? 64'd12 : 64'd20)+(kind==0 ? 0 : kind==1 ? 1 : 3);
      wr('h305,'h1000);wr('h105,'h2000);wr('h205,'h3000);
      wr('h140,'hbeef);wr('h240,'habcd);
      wr('h302,mode==0 ? 0 : '1);wr('h602,mode==2 ? '1 : 0);
      wr('h300,'h800);mret=1;tick();mret=0;
      wr('h600,'h180);wr('h100,u==0 ? 'h100 : 0);wr('h141,'h4000);
      sret=1;#1;if(pc!='h4000) $fatal(1,"SRET");tick();sret=0;
      if(!state.virt || state.privilege!=(u==0 ? PRIV_S : PRIV_U)) $fatal(1,"guest entry");
      check_csr('h600,0,1);check_csr('h240,0,1);check_csr('h140,'habcd,u!=0);
      to_vs=stage==0 && mode==2;
      trap=1;#1;
      if(target!=(mode==0 ? 'h1000 : to_vs ? 'h3000 : 'h2000)) $fatal(1,"trap destination");
      tick();trap=0;
      if(state.virt!=to_vs) $fatal(1,"V state");
      if(mode==0) begin
        m++;if(state.mcause!=cause || state.mepc!='h4200 || state.mtval!='h1234 ||
          !state.mstatus[39] || !state.mstatus[38]) $fatal(1,"M trap");
        mret=1;
      end else begin
        if(to_vs) vs++;else hs++;
        if(state.scause!=cause || state.sepc!='h4200 || state.stval!='h1234) $fatal(1,"S trap");
        if(!to_vs) begin
          if(!state.hstatus[7] || !state.hstatus[6] || state.hstatus[8]!=(u==0)) $fatal(1,"SPV");
          check_csr('h643,0,0);check_csr('h64a,0,0);check_csr('h140,'hbeef,0);
        end
        sret=1;
      end
      #1;if(pc!='h4200) $fatal(1,"saved pc");
      tick();sret=0;mret=0;
      if(!state.virt || state.privilege!=(u==0 ? PRIV_S : PRIV_U) || state.sscratch!='habcd)
        $fatal(1,"guest restore");
      checks++;
    end
    $display("TRAP_PASS cases=%0d VS=%0d HS=%0d M=%0d",checks,vs,hs,m);
    $finish;
  end
endmodule
