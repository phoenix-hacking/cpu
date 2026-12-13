`timescale 1ns/1ps
// Direct PMP boundary/priority matrix, plus CSR-programmed lock persistence.
// The oracle receives explicit byte intervals. It does not decode pmpaddr or
// reuse the RTL's NAPOT mask calculation.
module cpu04_pmp_boundary_tb;
  import cpu04_pkg::*;
  logic clk;
  initial begin clk=0;forever #5 clk=~clk;end
  logic rst_n=0;
  logic [15:0][7:0] cfg;
  logic [15:0][31:0] encoded;
  logic [31:0] address;
  logic [4:0] bytes;
  logic [1:0] privilege;
  logic wr,ex,allow;
  bit active[16],locked[16];
  bit [2:0] permission[16];
  longint unsigned first[16],limit[16];
  longint unsigned boundary_cases=0;
  int lock_cases=0,checks=0;
  logic [11:0] csr_addr=0;
  logic csr_valid=0,csr_commit=0,csr_illegal;
  logic [31:0] csr_source=0,csr_value;
  csr_state_t state;
  logic irq_pending,irq_wake,mret_illegal,wfi_illegal;
  logic [31:0] irq_cause,trap_vector,mret_pc;
  logic [1:0] current_privilege,data_privilege;

  cpu04_pmp dut(.cfg_i(cfg),.addr_i(encoded),.privilege_i(privilege),
    .address_i(address),.bytes_i(bytes),.write_i(wr),.execute_i(ex),.allow_o(allow));
  cpu04_csr registers(.clk_i(clk),.rst_ni(rst_n),.csr_valid_i(csr_valid),.csr_addr_i(csr_addr),
    .csr_op_i(2'b01),.csr_source_i(csr_source),.csr_read_i(1'b1),.csr_write_i(csr_valid),
    .csr_commit_i(csr_commit),.csr_rdata_o(csr_value),.csr_illegal_o(csr_illegal),
    .retire_success_i(1'b0),.trap_valid_i(1'b0),.trap_pc_i(32'b0),
    .trap_cause_i(32'b0),.trap_tval_i(32'b0),.mret_commit_i(1'b0),
    .irq_software_i(1'b0),.irq_timer_i(1'b0),.irq_external_i(1'b0),.time_i(64'b0),
    .irq_pending_o(irq_pending),.irq_wake_o(irq_wake),.irq_cause_o(irq_cause),
    .trap_vector_o(trap_vector),.mret_pc_o(mret_pc),.mret_illegal_o(mret_illegal),
    .wfi_illegal_o(wfi_illegal),.privilege_o(current_privilege),
    .data_privilege_o(data_privilege),.state_o(state));

  task automatic verify(input bit condition,input string id,input string detail);
    checks++;
    if(!condition)$fatal(1,"%s %s",id,detail);
  endtask
  function automatic bit expected_access;
    longint unsigned last;
    bit permitted;
    last={32'b0,address}+64'(bytes);
    if(bytes==0||last>64'h100000000)return 0;
    for(int entry=0;entry<16;entry++)begin
      if(active[entry]&&first[entry]<limit[entry]&&64'(address)<limit[entry]&&last>first[entry])begin
        permitted=(privilege==PRIV_M&&!locked[entry]);
        if(ex)permitted|=permission[entry][2];
        else if(wr)permitted|=permission[entry][1];
        else permitted|=permission[entry][0];
        return 64'(address)>=first[entry]&&last<=limit[entry]&&permitted;
      end
    end
    return privilege==PRIV_M;
  endfunction
  function automatic int width_at(input int n);
    case(n)0:return 0;1:return 1;2:return 2;3:return 4;4:return 8;default:return 16;endcase
  endfunction
  function automatic bit [2:0] permissions_at(input int n);
    case(n)0:return 0;1:return 1;2:return 3;3:return 4;4:return 5;default:return 7;endcase
  endfunction
  function automatic longint unsigned probe_at(input longint unsigned lo,hi,input int n);
    case(n)
      0:return lo-16;1:return lo-8;2:return lo-4;3:return lo-1;
      4:return lo;5:return lo+1;6:return lo+3;7:return lo+4;
      8:return hi-16;9:return hi-8;10:return hi-4;11:return hi-1;
      12:return hi;13:return hi+1;14:return 0;15:return 64'hfffffff0;
      16:return 64'hfffffffc;default:return 64'hffffffff;
    endcase
  endfunction
  task automatic reset_registers;
    @(negedge clk);rst_n=0;csr_valid=0;csr_commit=0;
    repeat(2)@(negedge clk);rst_n=1;
    verify(state.pmpcfg=='0&&state.pmpaddr=='0,"CPU04_PMP_COLD_RESET","cold reset clears all PMP state");
  endtask
  task automatic csr_store(input logic [11:0] number,input logic [31:0] value);
    @(negedge clk);csr_addr=number;csr_source=value;csr_valid=1;csr_commit=1;#1;
    verify(!csr_illegal,"CPU04_PMP_CSR_ACCESS","PMP CSR programming is legal in M");
    @(negedge clk);csr_valid=0;csr_commit=0;
  endtask
  initial begin
    cfg=0;encoded=0;address=0;bytes=0;privilege=PRIV_M;wr=0;ex=0;
    // 31 target/fallback placements x 8 geometries x 6 permission encodings
    // x 2 locks x 2 privilege modes x 3 access kinds x 6 sizes x 18 probes.
    for(int target=0;target<16;target++)
    for(int fallback=0;fallback<2;fallback++)if(fallback==0||target<15)
    for(int geometry=0;geometry<8;geometry++)
    for(int perm_index=0;perm_index<6;perm_index++)
    for(int lock_bit=0;lock_bit<2;lock_bit++)begin
      longint unsigned lo,hi,span;
      bit [1:0] mode;
      bit [647:0] observed_cells;
      observed_cells='0;
      cfg=0;encoded=0;lo=64'h1000;span=16;hi=lo+span;mode=0;
      for(int n=0;n<16;n++)begin active[n]=0;locked[n]=0;permission[n]=0;first[n]=0;limit[n]=0;end
      case(geometry)
        0:mode=0;
        1:begin mode=1;lo=target==0?0:64'h1000;hi=64'h2000;end
        2:begin mode=2;span=4;hi=lo+span;end
        3:begin mode=3;span=8;hi=lo+span;end
        4:begin mode=3;span=16;hi=lo+span;end
        5:begin mode=3;span=4096;hi=lo+span;end
        6:begin mode=3;lo=0;span=64'h100000000;hi=span;end
        default:begin mode=1;lo=target==0?0:64'h2000;hi=target==0?0:64'h1000;end
      endcase
      if(mode==1)begin
        if(target>0)encoded[target-1]=32'(lo>>2);
        encoded[target]=32'(hi>>2);
      end else if(mode==2)encoded[target]=32'(lo>>2);
      else if(mode==3)encoded[target]=32'((lo>>2)|((span>>3)-1));
      cfg[target]={1'(lock_bit),2'b0,mode,permissions_at(perm_index)};
      active[target]=mode!=0;locked[target]=1'(lock_bit);
      permission[target]=permissions_at(perm_index);first[target]=lo;limit[target]=hi;
      if(fallback!=0)begin
        cfg[target+1]=8'h1f;encoded[target+1]=32'h7ff;
        active[target+1]=1;permission[target+1]=7;first[target+1]=0;limit[target+1]=64'h4000;
      end
      for(int privilege_index=0;privilege_index<2;privilege_index++)
      for(int access_kind=0;access_kind<3;access_kind++)
      for(int width_index=0;width_index<6;width_index++)
      for(int probe=0;probe<18;probe++)begin
        bit expected;
        privilege=privilege_index==0?PRIV_U:PRIV_M;
        wr=access_kind==1;ex=access_kind==2;bytes=5'(width_at(width_index));
        address=32'(probe_at(lo,hi,probe));#1;expected=expected_access();
        checks++;boundary_cases++;
        if(allow!=expected)$fatal(1,"CPU04_PMP_BOUNDARY target=%0d fallback=%0d geometry=%0d cfg=%h mode=%0d access=%0d address=%h bytes=%0d got=%0d expected=%0d",
          target,fallback,geometry,cfg[target],privilege,access_kind,address,bytes,allow,expected);
        observed_cells[privilege_index*324+access_kind*108+width_index*18+probe]=1;
      end
      $display("CPU04_PMP_CELLS target=%0d fallback=%0d geometry=%0d permission=%0d lock=%0d checked=%0162h",
        target,fallback,geometry,perm_index,lock_bit,observed_cells);
    end
    // Locked TOR additionally protects its OFF predecessor's address. Each
    // row is programmed through actual CSR writes, never a DUT backdoor.
    for(int target=0;target<16;target++)for(int mode=1;mode<=3;mode++)begin
      logic [7:0] locked_cfg;
      logic [31:0] target_address;
      reset_registers();
      if(target>0)csr_store(12'h3b0+12'(target-1),32'h400);
      target_address=mode==1?32'h800:mode==2?32'h800:32'h801;
      csr_store(12'h3b0+12'(target),target_address);
      locked_cfg=8'h81|(8'(mode)<<3);
      csr_store(12'h3a0+12'(target/4),32'(locked_cfg)<<((target%4)*8));
      csr_store(12'h3a0+12'(target/4),0);
      csr_store(12'h3b0+12'(target),32'h900);
      verify(state.pmpcfg[target]==locked_cfg&&state.pmpaddr[target]==target_address,
        "CPU04_PMP_LOCK","locked entry survives configuration and address writes");
      if(target>0)begin
        csr_store(12'h3b0+12'(target-1),32'h600);
        verify(state.pmpaddr[target-1]==(mode==1?32'h400:32'h600),
          "CPU04_PMP_TOR_PREDECESSOR","only locked TOR protects preceding OFF address");
      end
      lock_cases++;
      $display("CPU04_PMP_LOCK_CELL target=%0d mode=%0d checked=1",target,mode);
    end
    reset_registers();
    verify(boundary_cases==1928448&&lock_cases==48,"CPU04_PMP_MATRIX_VACUITY","all declared products executed");
    $display("CPU04_PMP_BOUNDARY_PASS boundary_cases=%0d lock_cases=%0d checks=%0d",boundary_cases,lock_cases,checks);
    $finish;
  end
  initial begin #100000000;$fatal(1,"CPU04_PMP_MATRIX_TIMEOUT");end
  logic unused_state;
  assign unused_state=^{csr_value,state,irq_pending,irq_wake,irq_cause,trap_vector,
    mret_pc,mret_illegal,wfi_illegal,current_privilege,data_privilege};
endmodule
