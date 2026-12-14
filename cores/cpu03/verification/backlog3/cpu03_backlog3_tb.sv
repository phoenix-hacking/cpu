`timescale 1ns/1ps
/* verilator lint_off SYNCASYNCNET */
module cpu03_backlog3_tb;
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
  logic [15:0] decode_in=0;logic [31:0] decode_out;logic decode_bad;
  rv32c_decode decode_dut(.insn_i(decode_in),.insn_o(decode_out),.illegal_o(decode_bad));
  bit [7:0] memory[bit [31:0]];
  bit pending[2],saved_write[2],saved_error[2],held[2];
  logic [31:0] saved_addr[2],saved_data[2],saved_payload[2];logic [3:0] saved_mask[2];
  logic [68:0] held_payload[2];
  int remaining[2],waiting[2],reads[2],writes[2],io_reads,io_writes,io_effects;
  int delay=0,program_end=0,cells=0,compared=0,test_compared=0;
  int second_delay=0,second_base=0;bit inject_i=0,inject_d=0;logic [31:0] error_i_addr=0,error_d_addr=0,fault_pc,fault_tval;
  bit expect_ifault=0,expect_dfault=0;bit saw_second=0,saw_discard=0,saw_inflight=0,saw_buffer=0,saw_cached=0;
  int current_matrix=0;bit gate_data=0,saw_target_second=0,saw_redirect=0;logic [31:0] split_pc;
  function automatic bit device(input logic [31:0] addr);return addr>=32'h10000000&&addr<32'h20000000;endfunction
  function automatic logic [31:0] word(input logic [31:0] addr);
    logic [31:0] v;
    for(int b=0;b<4;b++)v[8*b+:8]=memory.exists(addr+32'(b))!=0?memory[addr+32'(b)]:8'((addr+32'(b))^((addr+32'(b))>>4)^32'ha7);
    return v;
  endfunction
  always_comb for(int p=0;p<2;p++)begin
    qr[p]=rst&&!pending[p]&&waiting[p]>=delay;
    sv[p]=rst&&pending[p]&&remaining[p]==0&&!(p==1&&gate_data&&!saw_target_second);if(p==0&&b3_active&&b3_rep==2&&saved_addr[p]==32'(b3_target)&&!b3_released)
      sv[p]=sv[p]&&(b3_timing==0?dbg.maintenance:dut.system_i.maintenance_q==3);
    sd[p]=saved_data[p];se[p]=saved_error[p];
  end
  always @(posedge clk)begin
    if(!rst)begin
      io_reads<=0;io_writes<=0;io_effects<=0;saw_second<=0;saw_discard<=0;saw_inflight<=0;saw_buffer<=0;saw_cached<=0;saw_target_second<=0;saw_redirect<=0;
      for(int p=0;p<2;p++)begin pending[p]<=0;remaining[p]<=0;waiting[p]<=0;reads[p]<=0;writes[p]<=0;held[p]<=0;end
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
          saved_error[p]<=p==0?(inject_i&&qa[p]==error_i_addr):(inject_d&&qa[p]==error_d_addr);
          remaining[p]<=p==1&&b3_rep!=0&&!dw?13:(p==0&&qa[p]==32'(second_base)?second_delay:delay);waiting[p]<=0;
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
        if($test$plusargs("CORRUPT_FENCE")&&current_matrix==10&&retired.pc==32'(b3_target)&&retired.rd_wdata==21)observed.rd_wdata^=1;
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
  int b3_rep,b3_timing,b3_kind,b3_target,b3_fence,b3_store,b3_newret,b3_oldret,b3_stores,b3_fences;
  bit b3_active,b3_released,b3_cached,b3_buffered,b3_inflight;
  logic [31:0] b3_old,b3_new;
  always @(posedge clk)if(rst&&b3_active)begin
    if(dut.system_i.p_dreq_valid&&dut.system_i.p_dreq_ready&&dut.system_i.p_dreq_write)begin
      b3_stores<=b3_stores+1;
      if(dut.system_i.icache.valid_q[(b3_target>>4)&1]&&dut.system_i.icache.tags_q[(b3_target>>4)&1]==27'(b3_target>>5))
        b3_cached<=1;
    end
    if(((dbg.pipe.stage_valid[2]&&dbg.pipe.ex_pc==32'(b3_fence))||(dbg.pipe.stage_valid[1]&&dbg.pipe.id_pc==32'(b3_fence)))&&
      ((dbg.pipe.stage_valid[1]&&dbg.pipe.id_pc==32'(b3_target)) ||
       (dbg.pipe.stage_valid[0]&&dbg.pipe.if_pc==32'(b3_target))))b3_buffered<=1;
    if(pending[0]&&saved_addr[0]==32'(b3_target)&&dbg.maintenance&&!b3_released)b3_inflight<=1;
    if(sv[0]&&sr[0]&&saved_addr[0]==32'(b3_target))b3_released<=1;
    if(retired.valid)begin
      if(retired.pc==32'(b3_fence))b3_fences<=b3_fences+1;
      if(retired.pc==32'(b3_target))begin
        if(retired.rd_wdata==21)b3_newret<=b3_newret+1;
        else if(retired.rd_wdata==1)b3_oldret<=b3_oldret+1;
        else $fatal(1,"CPU03_B3_MODIFIED_VALUE");
      end
    end
  end
  task automatic b3_fence_case(input int kind,input int representation,input int timing);
    int target,storepc,fencepc,stop,width;logic[31:0] value;
    b3_active=0;begin_case();b3_kind=kind;b3_rep=representation;b3_timing=timing;
    b3_released=0;b3_cached=0;b3_buffered=0;b3_inflight=0;b3_stores=0;b3_newret=0;b3_oldret=0;b3_fences=0;
    current_matrix=10;target=representation==0?'h100:(representation==1?'h5c:'h60);
    storepc=representation==0?'h108:(representation==1?'h50:'h54);fencepc=storepc+8;
    width=kind==0?2:4;b3_old=kind==0?32'h4285:32'h00100293;b3_new=kind==0?32'h42d5:32'h01500293;
    value=kind==1?b3_new>>16:b3_new;
    b3_target=target;b3_store=storepc;b3_fence=fencepc;
    li(1,32'(target+(kind==1?2:0)));li(2,value);li(3,32'(target));
    if(representation==0)begin
      li(31,32'(storepc));emit(enc_i(0,3,0,0,'h67));
      put(target,b3_old,width);put(target+width,enc_i(0,31,0,0,'h67));
      put(storepc,enc_s(0,2,1,kind==2?2:1));put(storepc+4,enc_i('h120,0,0,31));
      put(fencepc,32'h0000100f);put(fencepc+4,enc_i(0,3,0,0,'h67));put('h120,32'h00100073);stop='h120;
    end else begin
      while(program_end<storepc)emit(enc_i(0,0,0,0));
      emit(enc_s(0,2,1,kind==2?2:1));emit(enc_i(0,0,0,0));emit(32'h0000100f);emit(b3_old,width);stop=program_end;emit(32'h00100073);
    end
    delay=timing*2;b3_active=1;run_case(stop);b3_active=0;
    if(b3_stores!=1||b3_fences!=1||b3_newret!=1||b3_oldret!=(representation==0?1:0)||model.regs[5]!=21)
      $fatal(1,"CPU03_B3_FENCE_RETIRE rep=%0d stores=%0d fences=%0d old=%0d new=%0d",representation,b3_stores,b3_fences,b3_oldret,b3_newret);
    if((representation==0&&!b3_cached)||(representation==1&&!b3_buffered)||(representation==2&&!b3_inflight))
      $fatal(1,"CPU03_B3_REPRESENTATION rep=%0d cached=%0d buffered=%0d inflight=%0d",representation,b3_cached,b3_buffered,b3_inflight);
    if(word(32'(target))!=model.get_word(32'(target)))$fatal(1,"CPU03_B3_WRITEBACK_CODE");
    $display("CPU03_B3_CELL kind=%0d representation=%0d timing=%0d hits=1 compared=%0d stores=%0d fences=%0d new=%0d old=%0d",kind,representation,timing,test_compared,b3_stores,b3_fences,b3_newret,b3_oldret);cells++;
  endtask
  initial begin
    model=new();b3_active=0;
    for(int k=0;k<3;k++)for(int r=0;r<3;r++)for(int t=0;t<2;t++)b3_fence_case(k,r,t);
    $display("CPU03_B3_PASS cells=%0d compared=%0d",cells,compared);$finish;
  end
  initial begin #1000000000;$fatal(1,"CPU03_B3_TIMEOUT");end
endmodule
