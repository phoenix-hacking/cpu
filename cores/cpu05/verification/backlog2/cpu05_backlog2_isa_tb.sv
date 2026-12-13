`timescale 1ns/1ps
module cpu05_backlog2_isa_tb;
  // Behavioral agents deliberately update their software state in clock order.
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu05_program_pkg::*;
  logic clk,rst_n;
  initial begin clk=0;forever #5 clk=~clk;end
  logic cvalid,cready,crvalid,crready,clear_res,halted;
  mem_req_t creq,mreq,pending,held_core;
  mem_rsp_t crsp,mrsp;
  logic mvalid,mready,mrvalid,mrready,flush_done,flush_error;
  logic [63:0] hits,misses,writebacks,time_value;
  retire_t retired;
  csr_state_t csrs;
  program_image program_data;
  rv64_model model;
  rv64_memory physical;
  fp_vectors golden;
  bit memory_busy,core_busy,expected_sc,case_active,case_done;
  bit[63:0] expected_word;
  int delay_count,seed,max_delay,random_state,tests,events,bus_checks;
  string error_text;
  bit allow_mid_trap=0;bit[63:0] intermediate_pc;int intermediate_cause;
  cpu05_core #(.RESET_PC(64'h80000000)) dut(.clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
    .req_valid_o(cvalid),.req_ready_i(cready),.req_o(creq),.rsp_valid_i(crvalid),.rsp_ready_o(crready),.rsp_i(crsp),
    .reservation_clear_o(clear_res),.retire_o(retired),.csr_state_o(csrs),.halted_o(halted));
  cpu05_l2 cache(.clk_i(clk),.rst_ni(rst_n),.req_valid_i(cvalid),.req_ready_o(cready),.req_i(creq),
    .rsp_valid_o(crvalid),.rsp_ready_i(crready),.rsp_o(crsp),.reservation_clear_i(clear_res),
    .flush_i(1'b0),.flush_done_o(flush_done),.flush_error_o(flush_error),
    .mem_req_valid_o(mvalid),.mem_req_ready_i(mready),.mem_req_o(mreq),
    .mem_rsp_valid_i(mrvalid),.mem_rsp_ready_o(mrready),.mem_rsp_i(mrsp),
    .hit_count_o(hits),.miss_count_o(misses),.writeback_count_o(writebacks));
  function automatic int random_delay();
    random_state^=random_state<<13;random_state^=random_state>>17;random_state^=random_state<<5;
    return max_delay==0 ? 0 : int'($unsigned(random_state)%32'(max_delay+1));
  endfunction
  always @(posedge clk)begin
    if(!rst_n)begin
      memory_busy=0;core_busy=0;time_value=0;mrsp='0;delay_count=0;
    end else if(case_active)begin
      time_value++;
      model.tick(time_value);
      if(mvalid&&mready)begin
        if(memory_busy)$fatal(1,"External memory accepted duplicate request");
        pending=mreq;memory_busy=1;delay_count=random_delay();
        mrsp='0;mrsp.id=mreq.id;mrsp.error=physical.fault(mreq.addr,8);
        if(mreq.kind==MEM_READ)mrsp.rdata=physical.read(mreq.addr&~64'd7,8);
        else if(mreq.kind==MEM_WRITE)begin
          for(int k=0;k<8;k++)if(mreq.wstrb[k] && mreq.wdata[k*8+:8]!=model.memory.get8((mreq.addr&~64'd7)+64'(k)))
            $fatal(1,"CPU05_WRITEBACK data is not independently retired memory");
        end else $fatal(1,"Atomic escaped L2 serialization");
        bus_checks++;
      end
      if(mrvalid&&mrready)begin
        if(!memory_busy)$fatal(1,"External memory response has no owner");
        if(!mrsp.error && pending.kind==MEM_WRITE)physical.masked_write(pending.addr,pending.wdata,pending.wstrb);
        memory_busy=0;
      end
      if(cvalid&&cready)begin
        if(core_busy)$fatal(1,"Duplicate core transaction");
        held_core=creq;core_busy=1;expected_word=model.memory.read(creq.addr&~64'd7,8);
        expected_sc=model.reservation_valid&&model.reservation_byte_address==creq.addr&&model.reservation_bytes==(1<<int'(creq.size));
      end
      if(crvalid&&crready)begin
        if(!core_busy||crsp.id!=held_core.id)$fatal(1,"Core response identity mismatch");
        if(crsp.error)$fatal(1,"Unexpected core bus error in positive fixture");
        if(held_core.kind==MEM_READ||held_core.kind==MEM_LR||held_core.kind==MEM_AMO)begin
          if(crsp.rdata!=expected_word)$fatal(1,"CPU05_BUS read mismatch addr=%h got=%h expected=%h kind=%d",held_core.addr,crsp.rdata,expected_word,held_core.kind);
        end
        if(held_core.kind==MEM_SC&&crsp.sc_success!=expected_sc)$fatal(1,"CPU05_RESERVATION false SC outcome");
        if(!held_core.instruction)begin model.bus_result_valid=1;model.bus_result=expected_word;model.bus_sc_success=expected_sc;end
        core_busy=0;
      end
      #1;
      if(retired.valid)begin
        error_text=model.check(retired);
        if(error_text!="")$fatal(1,"CPU05_DIFF profile=%0d %s",program_data.profile,error_text);
        events++;
        if(retired.trap&&!(allow_mid_trap&&retired.pc==intermediate_pc&&retired.cause==64'(intermediate_cause)))begin
          if(retired.pc!=program_data.finish_pc||retired.cause!=program_data.finish_cause)
            $fatal(1,"Unexpected early trap profile=%0d pc=%h cause=%d",program_data.profile,retired.pc,retired.cause);
          case_done=1;
        end
      end
    end
  end
  always @(negedge clk)begin
    if(!rst_n || !case_active)begin mready=0;mrvalid=0;end
    else begin
      mready=!memory_busy && random_delay()%3!=1;
      if(memory_busy&&delay_count>0)delay_count--;
      mrvalid=memory_busy&&delay_count==0;
    end
  end
  task automatic run_product(input int width,unsigned_load,corner,compressed_case);
    int cycles;bit[63:0] a,b,data;
    @(negedge clk);rst_n=0;case_active=0;case_done=0;
    program_data=new(0,1);program_data.memory.bytes.delete();program_data.cursor=program_data.base;
    program_data.constants=0;program_data.instructions=0;program_data.emit(32'h00007f17);
    case(corner)
      0:begin a=0;b=0;data=0;end
      1:begin a=1;b=1;data=1;end
      2:begin a='1;b=2;data='1;end
      3:begin a=64'h8000000080000000;b='1;data=64'h8000000080008080;end
      4:begin a=64'h8000000000000000;b='1;data=64'h7fffffff7fff7f7f;end
      5:begin a=64'hfedcba9876543210;b=0;data=64'hff00ff00ff00ff00;end
      6:begin a=64'h7fffffffffffffff;b=64'h8000000000000001;data=64'h0123456789abcdef;end
      default:begin a=64'hffffffff80000001;b=64'h1234567880000000;data=64'h7654321089abcdef;end
    endcase
    program_data.literal(29,program_data.data_base);program_data.literal(1,data);
    program_data.emit(ss(0,1,29,width));program_data.emit(ri(0,29,width+(unsigned_load!=0?4:0),3,3));
    program_data.literal(1,a);program_data.literal(2,b);
    for(int f3=0;f3<8;f3++)begin
      program_data.emit(rr(1,2,1,f3,4+f3));
      if(f3==0||f3>=4)program_data.emit(rr(1,2,1,f3,12+f3,'h3b));
    end
    program_data.literal(2,program_data.data_base+64'd32);
    program_data.literal(8,program_data.data_base+64'd32);program_data.literal(9,a);
    case(compressed_case)
      0:begin program_data.half(16'h2485);end // C.ADDIW x9,1 (RV32 C.JAL encoding space).
      1:begin program_data.half(16'h9c05);end // C.SUBW.
      2:begin program_data.half(16'h9c25);end // C.ADDW.
      3:begin program_data.half(16'h1482);end // C.SLLI x9,32.
      4:begin program_data.half(16'h9001);end // C.SRLI x8,32.
      5:begin program_data.half(16'he004);program_data.half(16'h6004);end // C.SD/C.LD.
      6:begin program_data.half(16'hf026);program_data.half(16'h6582);end // C.SDSP/C.LDSP.
      default:begin
        program_data.enable_fp();program_data.float_literal(9,64'h3ff0000000000000);
        program_data.half(16'ha004);program_data.half(16'h2004);
        program_data.half(16'hb026);program_data.half(16'h2582);
      end
    endcase
    program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);
    physical=new();foreach(program_data.memory.bytes[address])physical.bytes[address]=program_data.memory.bytes[address];
    model=new(program_data.memory,golden);model.reset(64'h80000000,0);
    repeat(4)@(negedge clk);rst_n=1;case_active=1;cycles=0;
    while(!case_done&&cycles<100000)begin @(negedge clk);cycles++;end
    if(!case_done)$fatal(1,"CPU05_B2_ISA_TIMEOUT");case_active=0;tests++;
  endtask
  task automatic run_trap(input int lane,cause_kind);
    int cycles,size;bit[63:0] handler;
    @(negedge clk);rst_n=0;case_active=0;case_done=0;
    program_data=new(0,1);program_data.memory.bytes.delete();program_data.cursor=program_data.base;program_data.constants=0;
    program_data.emit(32'h00007f17);handler=program_data.base+64'h1000;
    program_data.literal(31,handler);program_data.emit(csr('h305,31,1,0));
    program_data.literal(29,program_data.data_base+64'(lane==1?4:0));program_data.literal(2,64'h87654321abcdef01);
    size=lane==2?3:2;program_data.emit(aa(2,0,29,size,3));
    intermediate_pc=program_data.cursor;intermediate_cause=cause_kind==0?11:cause_kind==1?3:2;
    program_data.emit(cause_kind==0?32'h00000073:cause_kind==1?32'h00100073:32'hffffffff);
    program_data.emit(aa(3,2,29,size,4));program_data.emit(aa(2,0,29,size,5));program_data.emit(aa(3,2,29,size,6));
    program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);
    program_data.cursor=handler;program_data.emit(csr('h341,0,2,20));program_data.emit(ri(4,20,0,20));
    program_data.emit(csr('h341,20,1,0));program_data.emit(32'h30200073);
    physical=new();foreach(program_data.memory.bytes[address])physical.bytes[address]=program_data.memory.bytes[address];
    model=new(program_data.memory,golden);model.reset(64'h80000000,0);
    repeat(4)@(negedge clk);allow_mid_trap=1;rst_n=1;case_active=1;cycles=0;
    while(!case_done&&cycles<100000)begin @(negedge clk);cycles++;end
    if(!case_done||model.x[4]!=1||model.x[6]!=0)$fatal(1,"CPU05_B2_TRAP_RESERVATION trap must clear old reservation and fresh retry succeeds");
    case_active=0;allow_mid_trap=0;tests++;
  endtask
  initial begin
    rst_n=0;seed=1;max_delay=7;tests=0;events=0;bus_checks=0;time_value=0;mrsp='0;mready=0;mrvalid=0;
    memory_busy=0;core_busy=0;case_active=0;case_done=0;
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));
    random_state=seed==0?1:seed;golden=new();
    for(int width=0;width<4;width++)for(int unsigned_load=0;unsigned_load<2;unsigned_load++)if(!(width==3&&unsigned_load==1))
      for(int corner=0;corner<8;corner++)for(int compressed_case=0;compressed_case<8;compressed_case++)begin
        run_product(width,unsigned_load,corner,compressed_case);
        $display("B2_CELL group=isa key=%0d/%0d/%0d/%0d",width,unsigned_load,corner,compressed_case);
      end
    for(int lane=0;lane<3;lane++)for(int cause_kind=0;cause_kind<3;cause_kind++)begin
      run_trap(lane,cause_kind);$display("B2_CELL group=lrsc_trap key=%0d/%0d",lane,cause_kind);
    end
    $display("B2_PASS cells=%0d checks=%0d",tests,events);$finish;
  end
endmodule
