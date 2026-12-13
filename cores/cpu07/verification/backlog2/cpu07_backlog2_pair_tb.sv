`timescale 1ns/1ps
module cpu07_backlog2_pair_tb;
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
  retire_t retired,retired1;cpu07_pkg::core_debug_t debug_state;int pair_events;
  csr_state_t csrs;
  program_image program_data;
  rv64_model model;
  rv64_memory physical;
  fp_vectors golden;
  bit memory_busy,core_busy,expected_sc,case_active,case_done;
  bit[63:0] expected_word;
  int delay_count,seed,max_delay,random_state,tests,events,bus_checks;
  string error_text;
  cpu07_core #(.RESET_PC(64'h80000000)) dut(.clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
    .dual_issue_enable_i(1'b1),.prediction_enable_i(1'b0),.gshare_i(1'b0),.debug_o(debug_state),
    .req_valid_o(cvalid),.req_ready_i(cready),.req_o(creq),.rsp_valid_i(crvalid),.rsp_ready_o(crready),.rsp_i(crsp),
    .reservation_clear_o(clear_res),.retire0_o(retired),.retire1_o(retired1),.csr_state_o(csrs),.halted_o(halted));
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
      if(retired1.valid)pair_events++;
      for(int lane=0;lane<2;lane++)begin
      retire_t observed;observed=lane==0?retired:retired1;
      if(observed.valid)begin
        error_text=model.check(observed);
        if(error_text!="")$fatal(1,"CPU05_DIFF profile=%0d %s",program_data.profile,error_text);
        events++;
        if(observed.trap)begin
          if(observed.pc!=program_data.finish_pc||observed.cause!=program_data.finish_cause)
            $fatal(1,"Unexpected early trap profile=%0d pc=%h cause=%d",program_data.profile,observed.pc,observed.cause);
          case_done=1;
        end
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
  function automatic logic [31:0] op(input int template_id, input int rd, input int rs1, input int rs2);
    logic [31:0] result;
    result = (32'(rs2) << 20) | (32'(rs1) << 15) | (32'(rd) << 7);
    case (template_id)
      0: result = 32'habcde037 | (32'(rd) << 7);
      1: result = 32'h12345017 | (32'(rd) << 7);
      2: result = (32'h321 << 20) | (32'(rs1) << 15) | (32'(rd) << 7) | 32'h13;
      3: result = result | 32'h2013;
      4: result = result | 32'h3013;
      5: result = result | 32'h4013;
      6: result = result | 32'h6013;
      7: result = result | 32'h7013;
      8: result = (32'h03f << 20) | (32'(rs1) << 15) | (32'(rd) << 7) | 32'h1013;
      9: result = (32'h03f << 20) | (32'(rs1) << 15) | (32'(rd) << 7) | 32'h5013;
      10: result = (32'h43f << 20) | (32'(rs1) << 15) | (32'(rd) << 7) | 32'h5013;
      11: result = result | 32'h33;
      12: result = result | 32'h40000033;
      13: result = result | 32'h1033;
      14: result = result | 32'h2033;
      15: result = result | 32'h3033;
      16: result = result | 32'h4033;
      17: result = result | 32'h5033;
      18: result = result | 32'h40005033;
      19: result = result | 32'h6033;
      20: result = result | 32'h7033;
      21: result = result | 32'h1b;
      22: result = result | 32'h101b;
      23: result = result | 32'h501b;
      24: result = result | 32'h4000501b;
      25: result = result | 32'h3b;
      26: result = result | 32'h4000003b;
      27: result = result | 32'h103b;
      28: result = result | 32'h503b;
      29: result = result | 32'h4000503b;
      30: result = result | 32'h3003; // LD is legal, but uses the serial LSU.
      31: result = 32'h0000006f | (32'(rd) << 7); // JAL is serial control.
      default: result = 0;
    endcase
    return result;
  endfunction

  function automatic bit uses_one(input int kind);
    return kind >= 2;
  endfunction
  function automatic bit uses_two(input int kind);
    return (kind >= 11 && kind <= 20) || kind >= 25;
  endfunction
  task automatic run_pair(input int older,younger,relation);
    int cycles,older_rd,older_rs1,younger_rd,younger_rs1,younger_rs2;bit expected_pair;bit[63:0] target;
    @(negedge clk);rst_n=0;case_active=0;case_done=0;pair_events=0;
    program_data=new(0,1);program_data.memory.bytes.delete();program_data.cursor=program_data.base;
    program_data.constants=0;program_data.instructions=0;program_data.emit(32'h00007f17);
    for(int regnum=1;regnum<30;regnum++)program_data.literal(regnum,64'h800000007fffffff+64'(regnum*971));
    if(program_data.cursor[2:0]!=0)program_data.emit(32'h00000013);
    older_rd=relation==7?0:7;older_rs1=relation==6?10:20;
    younger_rd=(relation==3||relation==5)?older_rd:10;
    younger_rs1=(relation==1||relation==4||relation==5||relation==7)?older_rd:11;
    younger_rs2=(relation==2||relation==4||relation==7)?older_rd:12;
    target=program_data.cursor;
    program_data.emit(op(older,older_rd,older_rs1,21));program_data.emit(op(younger,younger_rd,younger_rs1,younger_rs2));
    program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);
    physical=new();foreach(program_data.memory.bytes[address])physical.bytes[address]=program_data.memory.bytes[address];
    model=new(program_data.memory,golden);model.reset(64'h80000000,0);
    repeat(4)@(negedge clk);rst_n=1;case_active=1;cycles=0;expected_pair=!(older_rd!=0&&
      ((uses_one(younger)&&younger_rs1==older_rd)||(uses_two(younger)&&younger_rs2==older_rd)||older_rd==younger_rd));
    while(!case_done&&cycles<100000)begin
      @(negedge clk);cycles++;
      if(retired.valid&&retired.pc==target)begin
        if(retired1.valid!=expected_pair)$fatal(1,"CPU07_B2_PAIR_ACCEPT actual integrated accepted prefix differs");
        if(expected_pair&&(retired1.pc!=target+4||retired1.order!=retired.order+1))$fatal(1,"CPU07_B2_PAIR_ORDER");
      end
    end
    if(!case_done)$fatal(1,"CPU07_B2_PAIR_TIMEOUT");case_active=0;tests++;
  endtask
  task automatic run_serial_dependency(input int producer,consumer,zero,value_class);
    int cycles,destination;bit[63:0] value,target;bit saw_older;
    @(negedge clk);rst_n=0;case_active=0;case_done=0;pair_events=0;saw_older=0;
    program_data=new(0,1);program_data.memory.bytes.delete();program_data.cursor=program_data.base;
    program_data.constants=0;program_data.instructions=0;program_data.emit(32'h00007f17);
    value=consumer inside{0,3}?program_data.data_base+64'(value_class*8):(value_class==0?64'd0:64'h80000001);
    destination=zero!=0?0:7;
    program_data.literal(1,value);program_data.literal(2,1);program_data.literal(7,value^1);
    program_data.literal(27,program_data.data_base+128);program_data.literal(29,program_data.data_base);
    program_data.memory.write(program_data.data_base+128,value,8);
    program_data.memory.write(program_data.data_base,64'h1234567887654321,8);
    program_data.memory.write(program_data.data_base+8,64'habcd01239876fedc,8);
    // Physical address zero is a legal uncached endpoint in this fixture.
    // Its initial value equals the zero-address store's payload, allowing the
    // ordinary pre-retirement backing-write ownership oracle to stay enabled.
    program_data.memory.write(0,1,8);
    if(producer==3)begin program_data.literal(31,value);program_data.emit(csr('h340,31,1,0));end
    if(program_data.cursor[2:0]!=0)program_data.emit(32'h00000013);
    target=program_data.cursor;
    case(producer)
      0:program_data.emit(ri(0,1,0,destination));
      1:program_data.emit(ri(0,27,3,destination,3));
      2:program_data.emit(rr(1,2,1,0,destination));
      default:program_data.emit(csr('h340,0,2,destination));
    endcase
    case(consumer)
      0:program_data.emit(ri(0,destination,3,12,3));
      1:begin program_data.emit((32'(destination)<<15)|(32'd1<<20)|32'h00000463);program_data.emit(ri(99,0,0,15));end
      2:begin program_data.emit((32'(destination)<<20)|(32'd1<<15)|32'h00001463);program_data.emit(ri(99,0,0,15));end
      3:program_data.emit(ss(0,2,destination,3));
      default:program_data.emit(ss(0,destination,29,3));
    endcase
    program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);
    physical=new();foreach(program_data.memory.bytes[address])physical.bytes[address]=program_data.memory.bytes[address];
    model=new(program_data.memory,golden);model.reset(64'h80000000,0);
    repeat(4)@(negedge clk);rst_n=1;case_active=1;cycles=0;
    while(!case_done&&cycles<100000)begin
      @(negedge clk);cycles++;
      if(retired.valid&&retired.pc==target)begin saw_older=1;if(retired1.valid)$fatal(1,"CPU07_B2_SERIAL_DEP serialized dependent consumer paired");end
    end
    if(!case_done||!saw_older)$fatal(1,"CPU07_B2_SERIAL_DEP_TIMEOUT");case_active=0;tests++;
  endtask
  initial begin
    rst_n=0;seed=1;max_delay=0;tests=0;events=0;bus_checks=0;time_value=0;mrsp='0;mready=0;mrvalid=0;
    memory_busy=0;core_busy=0;case_active=0;case_done=0;
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));random_state=seed==0?1:seed;golden=new();
    for(int older=0;older<30;older++)for(int younger=0;younger<30;younger++)for(int relation=0;relation<8;relation++)begin
      run_pair(older,younger,relation);
      $display("B2_CELL group=pair key=%0d/%0d/%0d",older,younger,relation);
    end
    for(int producer=0;producer<4;producer++)for(int consumer=0;consumer<5;consumer++)for(int zero=0;zero<2;zero++)for(int value_class=0;value_class<2;value_class++)begin
      run_serial_dependency(producer,consumer,zero,value_class);
      $display("B2_CELL group=serial_dep key=%0d/%0d/%0d/%0d",producer,consumer,zero,value_class);
    end
    $display("B2_PASS cells=%0d checks=%0d",tests,events);$finish;
  end
endmodule
