// Additive full-core error-beat outcomes; original core_tb.sv campaigns remain unchanged.
`timescale 1ns/1ps
/* verilator lint_off SYNCASYNCNET */
module cpu03_backlog2_fault_tb;
  import cpu01_pkg::*;import cpu03_pkg::*;import cpu03_ref_pkg::*;
  class sparse_reference extends cpu03_reference;
    bit [7:0] bytes[bit [31:0]];
    virtual function bit address_valid(input bit [31:0] address,input int unsigned size);return size>0;endfunction
    virtual function bit [7:0] get_byte(input bit [31:0] address);
      return bytes.exists(address)!=0 ? bytes[address] : 8'(address^(address>>4)^32'ha7);
    endfunction
    virtual function void put_byte(input bit [31:0] address,input bit [7:0] value);bytes[address]=value;endfunction
  endclass
  logic clk=0,rst=0;always #5 clk=!clk;
  logic [1:0] qv,qr,sv,sr,se;logic [31:0] qa[2],sd[2];
  logic dw,halted;logic [31:0] dd,tp,tc,tv;logic [3:0] dm;logic [63:0] cycle,instret;
  cpu01_retire_t retired;cpu03_debug_t dbg;sparse_reference model;
  cpu03_core #(.ICACHE_LINES(2),.DCACHE_LINES(2)) dut(.clk_i(clk),.rst_ni(rst),
    .imem_req_valid_o(qv[0]),.imem_req_ready_i(qr[0]),.imem_req_addr_o(qa[0]),.imem_rsp_valid_i(sv[0]),.imem_rsp_ready_o(sr[0]),.imem_rsp_rdata_i(sd[0]),.imem_rsp_error_i(se[0]),
    .dmem_req_valid_o(qv[1]),.dmem_req_ready_i(qr[1]),.dmem_req_addr_o(qa[1]),.dmem_req_write_o(dw),.dmem_req_wdata_o(dd),.dmem_req_wstrb_o(dm),
    .dmem_rsp_valid_i(sv[1]),.dmem_rsp_ready_o(sr[1]),.dmem_rsp_rdata_i(sd[1]),.dmem_rsp_error_i(se[1]),
    .halted_o(halted),.trap_pc_o(tp),.trap_cause_o(tc),.trap_value_o(tv),.cycle_o(cycle),.instret_o(instret),.retire_o(retired),.debug_o(dbg));
  logic [15:0] decode_in;logic [31:0] decode_out;logic decode_bad;
  rv32c_decode decode_dut(.insn_i(decode_in),.insn_o(decode_out),.illegal_o(decode_bad));
  bit [7:0] memory[bit [31:0]];
  bit pending[2],saved_write[2],saved_error[2],held[2];
  logic [31:0] saved_addr[2],saved_data[2],saved_payload[2];logic [3:0] saved_mask[2];
  logic [68:0] held_payload[2];
  int remaining[2],waiting[2],reads[2],writes[2],io_reads,io_writes,io_effects;
  int delay=0,program_end=0,cells=0,compared=0,test_compared=0;
  int second_delay=0,second_base=0;bit inject_i=0,inject_d=0;logic [31:0] error_i_addr,error_d_addr,fault_pc,fault_tval;
  bit expect_ifault=0,expect_dfault=0;bit saw_second=0,saw_discard=0,saw_inflight=0,saw_buffer=0,saw_cached=0;
  bit error_d_write=0;int bus_errors[2];
  int current_matrix=0;bit gate_data=0,saw_target_second=0,saw_redirect=0;logic [31:0] split_pc;
  function automatic bit device(input logic [31:0] addr);return addr>=32'h10000000&&addr<32'h20000000;endfunction
  function automatic logic [31:0] word(input logic [31:0] addr);
    logic [31:0] v;
    for(int b=0;b<4;b++)v[8*b+:8]=memory.exists(addr+32'(b))!=0?memory[addr+32'(b)]:8'((addr+32'(b))^((addr+32'(b))>>4)^32'ha7);
    return v;
  endfunction
  always_comb for(int p=0;p<2;p++)begin
    qr[p]=rst&&!pending[p]&&waiting[p]>=delay;
    sv[p]=rst&&pending[p]&&remaining[p]==0&&!(p==1&&gate_data&&!saw_target_second);sd[p]=saved_data[p];se[p]=saved_error[p];
  end
  always @(posedge clk)begin
    if(!rst)begin
      io_reads<=0;io_writes<=0;io_effects<=0;saw_second<=0;saw_discard<=0;saw_inflight<=0;saw_buffer<=0;saw_cached<=0;saw_target_second<=0;saw_redirect<=0;
      for(int p=0;p<2;p++)begin bus_errors[p]<=0;pending[p]<=0;remaining[p]<=0;waiting[p]<=0;reads[p]<=0;writes[p]<=0;held[p]<=0;end
    end else begin
      if(dbg.pipe.fetch_discard)saw_discard<=1;
      if(dbg.pipe.redirect)saw_redirect<=1;
      if(dut.system_i.fetch_pc_q==split_pc && dut.system_i.fetch_q==5)saw_target_second<=1;
      if(dbg.maintenance&&dbg.icache.refill)saw_inflight<=1;
      if(dbg.pipe.stage_valid[0]||dbg.pipe.stage_valid[1])saw_buffer<=1;
      if(dbg.icache.hit)saw_cached<=1;
      for(int p=0;p<2;p++)begin
        if(held[p]&&(!qv[p]||{p==1?dw:1'b0,p==1?dm:4'b0,qa[p],p==1?dd:32'b0}!==held_payload[p]))$fatal(1,"CORE_REQUEST_OWNER");
        held[p]<=qv[p]&&!qr[p];held_payload[p]<={p==1?dw:1'b0,p==1?dm:4'b0,qa[p],p==1?dd:32'b0};
        if(qv[p]&&!pending[p]&&!qr[p])waiting[p]<=waiting[p]+1;
        if(pending[p]&&remaining[p]>0)remaining[p]<=remaining[p]-1;
        if(sv[p]&&sr[p])begin
          if(se[p])bus_errors[p]<=bus_errors[p]+1;
          if(saved_write[p]&&!saved_error[p])begin
            for(int b=0;b<4;b++)if(saved_mask[p][b])memory[saved_addr[p]+32'(b)]=saved_payload[p][8*b+:8];
            if(device(saved_addr[p]))io_effects<=io_effects+1;
          end
          pending[p]<=0;
        end
        if(qv[p]&&qr[p])begin
          if(qa[p][1:0]!=0||pending[p]||(p==0&&device(qa[p])))$fatal(1,"CORE_BUS_ADDRESS");
          pending[p]<=1;saved_addr[p]<=qa[p];saved_data[p]<=word(qa[p]);saved_write[p]<=p==1&&dw;
          saved_payload[p]<=p==1?dd:0;saved_mask[p]<=p==1?dm:0;
          saved_error[p]<=p==0?(inject_i&&qa[p]==error_i_addr&&bus_errors[p]==0):(inject_d&&qa[p]==error_d_addr&&dw==error_d_write);
          remaining[p]<=p==0&&qa[p]==32'(second_base)?second_delay:delay;waiting[p]<=0;
          if(p==0&&qa[p]==32'(second_base))saw_second<=1;
          if(p==1&&dw)begin
            writes[p]<=writes[p]+1;
            if(!device(qa[p]))for(int b=0;b<4;b++)if(dm[b]&&dd[8*b+:8]!==model.get_byte(qa[p]+32'(b)))$fatal(1,"CORE_WRITEBACK_VALUE");
          end else reads[p]<=reads[p]+1;
          if(p==1&&device(qa[p]))begin if(dw)io_writes<=io_writes+1;else io_reads<=io_reads+1;end
        end
      end
    end
  end
  function automatic logic [31:0] enc_i(input int imm,rs1,f3,rd,input int op='h13);return {12'(imm),5'(rs1),3'(f3),5'(rd),7'(op)};endfunction
  function automatic logic [31:0] enc_s(input int imm,rs2,rs1,f3);return {7'(imm>>5),5'(rs2),5'(rs1),3'(f3),5'(imm),7'h23};endfunction
  task automatic put(input int addr,input logic [31:0] v,input int size=4);
    for(int b=0;b<size;b++)begin memory[32'(addr+b)]=v[8*b+:8];model.put_byte(32'(addr+b),v[8*b+:8]);end
  endtask
  task automatic emit(input logic [31:0] v,input int size=4);put(program_end,v,size);program_end+=size;endtask
  task automatic li(input int r,input logic [31:0] v);
    logic [31:0] top;top=(v+32'h800)&32'hfffff000;emit({top[31:12],5'(r),7'h37});emit(enc_i(int'(v-top),r,0,r));
  endtask
  task automatic begin_case;
    @(negedge clk);rst=0;repeat(2)@(negedge clk);#1;
    model.bytes.delete();memory.delete();model.reset_state();program_end=0;test_compared=0;
    inject_i=0;inject_d=0;expect_ifault=0;expect_dfault=0;fault_pc=0;fault_tval=0;second_delay=0;second_base=-1;gate_data=0;split_pc=32'hffffffff;
  endtask
  task automatic run_case(input int stop_pc,input bit terminal=1);
    cpu01_retire_t expected,observed;int guard;bit done;
    rst=1;guard=0;done=0;
    while(!done)begin
      @(negedge clk);#1;
      if(retired.valid)begin
        expected=model.step(expect_ifault&&model.pc==fault_pc,expect_dfault&&model.pc==fault_pc,fault_tval);
        observed=retired;
        if($test$plusargs("CORRUPT_LENGTH")&&current_matrix==4&&retired.pc==32'(stop_pc)&&!retired.trap)observed.next_pc^=2;
        if($test$plusargs("CORRUPT_LOAD")&&current_matrix==8&&retired.mem_rmask!=0)observed.rd_wdata^=1;
        if($test$plusargs("CORRUPT_FETCH")&&current_matrix==5&&retired.pc==split_pc)observed.insn^=32'h00010000;
        if($test$plusargs("CORRUPT_FENCE")&&current_matrix==10&&retired.pc==32'(stop_pc))observed.rd_wdata^=1;
        if(observed!==expected)$fatal(1,"CORE_RETIRE matrix=%0d pc=%h word=%h expected=%h observed=%h",current_matrix,retired.pc,retired.insn,expected,observed);
        compared++;test_compared++;
        if(retired.pc==32'(stop_pc))done=1;
      end
      if(guard++>10000)$fatal(1,"CORE_TIMEOUT matrix=%0d pc=%h",current_matrix,model.pc);
    end
    if(terminal)begin
      while(!halted)begin @(negedge clk);#1;if(retired.valid)$fatal(1,"CORE_DUPLICATE_TERMINAL");end
      if(!model.halted||tp!=32'(stop_pc)||tc!=expected.cause||tv!=expected.tval)$fatal(1,"CORE_TERMINAL_STATE");
      repeat(2)begin @(negedge clk);#1;if(retired.valid||qv!=0)$fatal(1,"CORE_TERMINAL_EFFECT");end
    end
  endtask
  task automatic record_cell(input string key);
    $display("CPU03_CORE_CELL %s hits=1 compared=%0d",key,test_compared);cells++;
  endtask
  function automatic int register_class(input logic [15:0] c);
    // Distinguish every register encoded value; x0/SP/prime/non-prime are
    // not merged, and the second register's zero restriction is orthogonal.
    return int'(c[11:7])*2+int'(c[6:2]!=0);
  endfunction
  task automatic compressed_matrix;
    bit seen[27][2][64];bit legal;int family,rc,target;logic [31:0] expanded;
    logic [15:0] code;logic [31:0] dut_expanded;int tested=0;
    current_matrix=4;
    foreach(seen[f,l,r])seen[f][l][r]=0;
    for(int n=0;n<65536;n++)if((n&3)!=3)begin
      code=16'(n);expanded=ref_expand16(code,legal,family);decode_in=code;#1;
      if(decode_bad==legal || (legal && decode_out!==expanded))$fatal(1,"CORE_DECOMPRESS");
      rc=register_class(code);family++;
      if(!seen[family][legal][rc])begin
        seen[family][legal][rc]=1;
        for(int offset=0;offset<16;offset+=2)begin
          begin_case();for(int r=1;r<32;r++)emit(enc_i(1024,0,0,r));
          target='h100+offset;emit(ref_jump(target-program_end,0));
          put(target,32'(code),2);put(target+2,32'h00100073);
          run_case(target,0);
          record_cell($sformatf("matrix=compressed family=%0d legal=%0d registers=%0d offset=%0d code=%0d",family-1,legal,rc,offset,n));tested++;
        end
      end
    end
    $display("CPU03_COMPRESSED_INTEGRATION patterns=49152 tested=%0d",tested);
  endtask
  task automatic width_matrix;
    int f3,addr,stop,loads;
    current_matrix=8;
    for(int width=0;width<3;width++)for(int lane=0;lane<4;lane+=1<<width)
    for(int load=0;load<5;load++)for(int boundary=0;boundary<2;boundary++)for(int hit=0;hit<2;hit++)begin
      begin_case();f3=load<3?load:load+1;addr='h2000+(boundary?12:0)+lane;
      li(1,32'(addr));li(2,32'h81ff7fa5);
      if(hit)emit(enc_i(-lane,1,2,4,3));
      emit(enc_s(0,2,1,width));
      // Read every legal lane of the requested width before and after eviction.
      loads=f3==0||f3==4?4:(f3==1||f3==5?2:1);
      for(int l=0;l<loads;l++)emit(enc_i(-lane+l*(4/loads),1,f3,5,3));
      emit(enc_i(32-lane,1,2,6,3));
      for(int l=0;l<loads;l++)emit(enc_i(-lane+l*(4/loads),1,f3,7,3));
      emit(32'h0000100f);stop=program_end;emit(32'h00100073);run_case(stop);
      if(word(32'(addr)&~3)!==model.get_word(32'(addr)&~3))$fatal(1,"CORE_BYTE_PERSISTENCE");
      record_cell($sformatf("matrix=width store=%0d lane=%0d load=%0d boundary=%0d hit=%0d",1<<width,lane,f3,boundary,hit));
    end
  endtask
  task automatic device_matrix;
    logic [31:0] devs[2],nearby[2];int stop,pre;logic [63:0] dh;
    current_matrix=11;devs='{'h10000000,'h1ffffffc};nearby='{'h0ffffffc,'h20000000};
    for(int writing=0;writing<2;writing++)for(int boundary=0;boundary<2;boundary++)for(int failed=0;failed<2;failed++)for(int neighboring=0;neighboring<2;neighboring++)begin
      begin_case();li(1,devs[boundary]);li(2,32'h5a81ff7f);li(3,nearby[boundary]);
      if(neighboring)begin emit(enc_i(0,3,2,4,3));emit(enc_i(0,3,2,4,3));end
      pre=program_end;
      emit(writing?enc_s(0,2,1,2):enc_i(0,1,2,5,3));
      if(failed)begin inject_d=1;error_d_addr=devs[boundary];fault_pc=32'(pre);expect_dfault=1;stop=pre;end
      else begin
        emit(writing?enc_s(0,2,1,2):enc_i(0,1,2,5,3));
        if(neighboring)emit(enc_i(0,3,2,6,3));
        stop=program_end;emit(32'h00100073);
      end
      run_case(stop);
      if(io_reads!=(writing?0:(failed?1:2))||io_writes!=(writing?(failed?1:2):0)||io_effects!=(writing&&!failed?2:0))$fatal(1,"CORE_DEVICE_ONCE");
      dh=dbg.dcache.hits;
      if(dh!=64'(neighboring?(failed?1:2):0))$fatal(1,"CORE_DEVICE_ALLOCATION hits=%0d",dh);
      if(failed&&word(devs[boundary])!==model.get_word(devs[boundary]))$fatal(1,"CORE_DEVICE_FAILURE_ATOMIC");
      record_cell($sformatf("matrix=device write=%0d boundary=%0d error=%0d neighboring=%0d",writing,boundary,failed,neighboring));
    end
  endtask
  task automatic split_matrix;
    int addresses[5],target,stop;logic [31:0] branch;
    current_matrix=5;addresses='{'h102,'h106,'h10a,'h10e,'hffe};
    for(int boundary=0;boundary<5;boundary++)for(int redirect=0;redirect<2;redirect++)
    for(int latency=0;latency<(boundary>=3?3:1);latency++)
    for(int failure=0;failure<(boundary>=3?5:1);failure++)begin
      begin_case();target=addresses[boundary];split_pc=32'(target);li(1,32'h3000);
      emit(ref_jump(target-(redirect?8:0)-program_end,0));
      if(redirect)begin
        put(target-8,enc_i(0,1,2,2,3));branch=ref_branch(36,0,0);put(target-4,branch);
        put(target+32,enc_i(99,0,0,7));put(target+36,32'h00100073);stop=target+36;gate_data=1;
      end else begin put(target+4,32'h00100073);stop=target+4;end
      put(target,enc_i(42,0,0,7));
      second_base=(target+2)&~15;second_delay=latency==0?0:(latency==1?3:30);
      if(failure!=0)begin
        inject_i=1;error_i_addr=32'(second_base+4*(failure-1));
        if(!redirect)begin expect_ifault=1;fault_pc=32'(target);fault_tval=32'(target+2);stop=target;end
      end
      run_case(stop);
      if(!saw_target_second || (boundary>=3 && !saw_second) || (redirect && !saw_redirect))$fatal(1,"CORE_SPLIT_NONVACUOUS");
      record_cell($sformatf("matrix=split boundary=%0d redirect=%0d latency=%0d failure=%0d",boundary,redirect,latency,failure));
    end
  endtask
  task automatic cache_fault_matrix;
    int target;current_matrix=9;
    for(int port=0;port<2;port++)for(int dirty=0;dirty<(port==0?1:2);dirty++)
    for(int kind=0;kind<(port==1&&dirty==1?2:1);kind++)for(int beat=0;beat<4;beat++)begin
      begin_case();
      if(port==0)begin
        li(3,32'ha55a7e81);target='h400;emit(ref_jump(target-program_end,0));put(target,enc_i(42,0,0,3));
        inject_i=1;error_i_addr=32'(target+beat*4);expect_ifault=1;fault_pc=32'(target);fault_tval=32'(target);
      end else begin
        li(1,32'h2000);li(2,32'h81ff7fa5);li(3,32'ha55a7e81);
        emit(dirty!=0?enc_s(0,2,1,2):enc_i(0,1,2,4,3));target=program_end;emit(enc_i(32,1,2,3,3));
        inject_d=1;error_d_write=kind==1;error_d_addr=32'('h2000+(kind==1?0:32)+4*beat);
        expect_dfault=1;fault_pc=32'(target);
      end
      run_case(target);
      if(bus_errors[port]!=1 || bus_errors[1-port]!=0)$fatal(1,"CORE_CACHE_ERROR_COUNT port=%0d counts=%0d/%0d dirty=%0d kind=%0d beat=%0d",port,bus_errors[0],bus_errors[1],dirty,kind,beat);
      if(port==1 && (reads[1]!=(kind==1?4:5+beat) || writes[1]!=(kind==1?beat+1:(dirty!=0?4:0))))$fatal(1,"CORE_CACHE_ERROR_BEAT");
      record_cell($sformatf("matrix=trap port=%0d dirty=%0d kind=%0d beat=%0d",port,dirty,kind,beat));
    end
  endtask
  initial begin
    string suite;model=new();void'($value$plusargs("DELAY=%d",delay));
    if(!$value$plusargs("SUITE=%s",suite))suite="cachefault";
    if(suite!="cachefault")$fatal(1,"CORE_SUITE");cache_fault_matrix();
    $display("CPU03_CORE_PASS suite=%s cells=%0d compared=%0d delay=%0d",suite,cells,compared,delay);$finish;
  end
  initial begin #100000000000;$fatal(1,"CORE_GLOBAL_TIMEOUT");end
endmodule
