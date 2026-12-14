`timescale 1ns/1ps
module cpu09_backlog4_mmio_tb;
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;import cpu05_ref_pkg::*;import cpu05_program_pkg::*;import cpu08_program_pkg::*;
  localparam int CPU=9;
  logic clk,rst_n;initial begin clk=0;forever #5 clk=~clk;end
  logic valid,ready,response_valid,response_ready,clear_res,halted;
  mem_req_t request,pending;mem_rsp_t response;
  retire_t retired[2];csr_state_t csrs;cpu08_pkg::backend_debug_t dbg;
  cpu08_pkg::allocation_t allocation[2];cpu08_pkg::issue_t issue[cpu08_pkg::FU_COUNT];cpu08_pkg::result_t result[cpu08_pkg::FU_COUNT];
  logic[cpu08_pkg::FU_COUNT-1:0] issue_ready,result_ready;
  logic[63:0] clock_count;logic[11:0] irq;bit serial_baseline,active,done,busy;int delay_left,max_delay;
  logic[63:0] expected_word,target_pc,target_addr,young_pc;logic commit_ready;
  program_image program_data;scheduling_image schedule;rv64_model model;rv64_memory physical;fp_vectors golden;
  retire_t trace[$];byte unsigned saved_memory[longint unsigned];logic[63:0] saved_x[32],saved_f[32];
  int events,checks,cells,case_events,case_serial,case_memory,case_younger,case_irq,full_cycles,physical_empty;
  int case_device,case_data_sequence;int trace_index,performance_cells;logic[63:0] first_cycles;string current,which;bit inject_irq,mutate;
  cpu09_backlog4_controlled_core #(.RESET_PC(64'h80000000),.ENTRIES(8)) dut(
    .clk_i(clk),.rst_ni(rst_n),.serial_baseline_i(serial_baseline),.irq_i(irq),.time_i(clock_count),
    .prediction_enable_i(1'b1),.gshare_i(1'b1),.commit_ready_i(commit_ready),
    .req_valid_o(valid),.req_ready_i(ready),.req_o(request),.rsp_valid_i(response_valid),.rsp_ready_o(response_ready),.rsp_i(response),
    .reservation_clear_o(clear_res),.retire0_o(retired[0]),.retire1_o(retired[1]),.csr_state_o(csrs),.halted_o(halted),
    .debug_o(dbg),.allocation_o(allocation),.issue_o(issue),.issue_ready_o(issue_ready),.result_o(result),.result_ready_o(result_ready),
    .predictor_debug_o(),.fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.service_requests_o(),.context_flushes_o());
  task automatic require(input bit ok,input string label);checks++;if(!ok)$fatal(1,"%s cpu=%0d cell=%s",label,CPU,current);endtask
  always @(posedge clk)begin
    if(!rst_n)begin busy=0;response='0;clock_count=0;delay_left=0;end
    else if(active)begin
      clock_count++;model.tick(clock_count,irq);
      if(dbg.occupancy==8)full_cycles++;
      if(CPU==10&&dbg.free_integer==0)physical_empty++;
      for(int p=0;p<cpu08_pkg::FU_COUNT;p++)begin
        if(issue[p].valid&&issue_ready[p]&&p==cpu08_pkg::FU_SERIAL)case_serial++;
        if(result[p].valid&&result_ready[p]&&(p==cpu08_pkg::FU_ALU0||p==cpu08_pkg::FU_ALU1)&&dbg.occupancy>1)case_younger++;
      end
      if(valid&&ready)begin
        require(!busy,"B4_CORE_BUS_OWNER");pending=request;busy=1;delay_left=max_delay;
        response='0;response.id=request.id;response.error=physical.fault(request.addr,8);
        expected_word=physical.read(request.addr&~64'd7,8);
        if(request.kind==MEM_READ)response.rdata=expected_word;
        else if(request.kind==MEM_WRITE)begin if(!response.error)physical.masked_write(request.addr,request.wdata,request.wstrb);end
        else $fatal(1,"B4_CORE_UNSUPPORTED_BUS_KIND");
        if(!request.instruction)begin
          if(which=="memory"&&(request.addr==target_addr||request.addr==target_addr+8))begin
            require(case_data_sequence<2,"B4_MMIO_NO_DUPLICATE_MEMORY");
            require(request.kind==(case_data_sequence==0?MEM_WRITE:MEM_READ),"B4_MMIO_STORE_BEFORE_LOAD");
            case_data_sequence++;
          end
          if(which=="memory"&&request.addr==64'h10000000)begin
            require(case_data_sequence==2,"B4_MMIO_SAFE_BOUNDARY");case_device++;
          end
          require(expected_word==model.memory.read(request.addr&~64'd7,8),"B4_CORE_BUS_ORACLE");
          if((request.addr&~64'd7)==target_addr)begin
            case_memory++;
            if(inject_irq)irq[11]=1;
          end
        end
      end
      if(response_valid&&response_ready)begin
        require(busy&&response.id==pending.id,"B4_CORE_RESPONSE_OWNER");
        if(!pending.instruction)begin model.bus_result_valid=1;model.bus_result=expected_word;model.bus_sc_success=0;end
        busy=0;
      end
      #1;
      for(int lane=0;lane<2;lane++)if(retired[lane].valid)begin
        retire_t observed;string error_text;
        observed=retired[lane];if(mutate&&case_events==0)observed.rd_data^=1;
        error_text=model.check(observed);require(error_text=="","B4_CORE_ISA");
        if(which=="performance")begin
          if(!serial_baseline)trace.push_back(observed);
          else begin require(trace_index<trace.size()&&observed==trace[trace_index],"B4_CORE_SAME_WORK");trace_index++;end
        end
        events++;case_events++;
        if(observed.trap)begin
          require(observed.cause==program_data.finish_cause,"B4_CORE_EXPECTED_TRAP");
          if(!observed.interrupt_taken)require(observed.pc==program_data.finish_pc,"B4_CORE_EXPECTED_FAULT_PC");
          else case_irq++;
          done=1;
        end
      end
    end
  end
  always @(negedge clk)begin
    if(!rst_n||!active)begin ready=0;response_valid=0;end
    else begin
      ready=!busy;
      if(busy&&delay_left>0)delay_left--;
      response_valid=busy&&delay_left==0;
    end
  end
  task automatic empty_image;
    program_data=new(0,1);program_data.memory=new();program_data.cursor=program_data.base;program_data.constants=0;program_data.instructions=0;program_data.finish_cause=3;
    program_data.emit(32'h00007f17);
  endtask
  task automatic run_program;
    int watchdog;
    @(negedge clk);rst_n=0;active=0;done=0;irq=0;case_device=0;case_data_sequence=0;case_events=0;case_serial=0;case_memory=0;case_younger=0;case_irq=0;full_cycles=0;physical_empty=0;trace_index=0;commit_ready=1;
    physical=new();foreach(program_data.memory.bytes[address])physical.bytes[address]=program_data.memory.bytes[address];
    model=new(program_data.memory,golden);model.reset(64'h80000000,0);
    repeat(3)@(negedge clk);rst_n=1;active=1;watchdog=0;
    while(!done&&watchdog<100000)begin @(negedge clk);watchdog++;end
    require(done&&case_events>0,"B4_CORE_PROGRESS");active=0;
    foreach(model.memory.bytes[address])require(physical.get8(address)==model.memory.get8(address),"B4_CORE_FINAL_MEMORY");
    require(csrs.fcsr==model.state.fcsr&&csrs.mcause==model.state.mcause&&csrs.mepc==model.state.mepc,"B4_CORE_FINAL_CSR");
  endtask
  task automatic memory_matrix;
    for(int kind=0;kind<4;kind++)for(int event_kind=0;event_kind<3;event_kind++)for(int padding=0;padding<2;padding++)for(int delay=0;delay<2;delay++)begin
      current=$sformatf("kind=%0d:event=%0d:padding=%0d:delay=%0d",kind,event_kind,padding,delay);empty_image();
      target_addr=kind>=2?64'h10000000:program_data.data_base;program_data.literal(29,target_addr);
      program_data.memory.write(target_addr,64'h1111222233334444,8);program_data.emit(ri(733,0,0,1));program_data.emit(ri(7,0,0,2));
      if(event_kind==2)begin program_data.literal(28,64'h800);program_data.emit(csr('h304,28,1,0));program_data.emit(ri(8,0,0,28));program_data.emit(csr('h300,28,2,0));end
      program_data.emit(rr(1,2,1,4,10));target_pc=program_data.cursor;
      if(kind%2==0)program_data.emit(ri(event_kind==1?1:0,29,3,11,3));else program_data.emit(ss(event_kind==1?1:0,10,29,3));
      young_pc=program_data.cursor;for(int n=0;n<(padding!=0?12:1);n++)program_data.emit(ri(17+n,0,0,15+n%10));
      if(event_kind==2)for(int n=0;n<40;n++)program_data.emit(ri(n,0,0,5+n%8));
      program_data.finish_pc=event_kind==1?target_pc:program_data.cursor;
      program_data.finish_cause=event_kind==1?(kind%2==0?4:6):(event_kind==2?64'h800000000000000b:3);
      program_data.emit(32'h00100073);inject_irq=event_kind==2;max_delay=delay==0?0:7;serial_baseline=0;
      run_program();require(case_serial>0&&((event_kind==1&&case_memory==0)||(event_kind!=1&&case_memory==1)),"B4_CORE_SERIAL_COUNTS");
      require(case_irq==(event_kind==2?1:0),"B4_CORE_IRQ_DRAIN");
      $display("CPU%02d_BACKLOG4_CORE_CELL key=%s checks=%0d events=%0d memory=%0d serial=%0d arithmetic=%0d irq=%0d",CPU,current,checks,events,case_memory,case_serial,case_younger,case_irq);cells++;
    end
  endtask
  task automatic store_matrix;
    logic[63:0] branch_pc,join_pc;bit[31:0] branch_insn;
    for(int readiness=0;readiness<4;readiness++)for(int alias_kind=0;alias_kind<2;alias_kind++)for(int mmio=0;mmio<3;mmio++)for(int squash=0;squash<2;squash++)for(int delay=0;delay<2;delay++)begin
      current=$sformatf("ready=%0d:alias=%0d:mmio=%0d:squash=%0d:delay=%0d",readiness,alias_kind,mmio,squash,delay);empty_image();
      target_addr=program_data.data_base;program_data.literal(29,target_addr);program_data.literal(28,64'h10000000);program_data.memory.write(target_addr,64'h8877665544332211,8);program_data.memory.write(target_addr+8,64'h123456789abcdef0,8);
      program_data.emit(ri(733,0,0,1));program_data.emit(ri(7,0,0,2));program_data.emit(ri(104,0,0,10));
      program_data.emit(rr(1,2,1,4,21));branch_pc=program_data.cursor;program_data.emit(ri(0,0,0,0));
      if((readiness&1)!=0)begin program_data.emit(rr(1,1,2,4,20));program_data.emit(rr(0,20,29,0,29));end
      if((readiness&2)!=0)program_data.emit(rr(1,2,1,4,10));
      target_pc=program_data.cursor;program_data.emit(ss(0,10,29,3));program_data.emit(ri(alias_kind==0?8:0,29,3,11,3));
      if(mmio==1)program_data.emit(ri(0,28,3,12,3));if(mmio==2)program_data.emit(ss(0,11,28,3));
      for(int n=0;n<8;n++)program_data.emit(ri(17+n,0,0,15+n));
      join_pc=program_data.cursor;branch_insn=ref_branch(int'(join_pc-branch_pc),21,squash!=0?1:0);program_data.memory.write(branch_pc,{32'b0,branch_insn},4);
      program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);inject_irq=0;max_delay=delay==0?0:7;serial_baseline=0;
      run_program();
      require(case_device==((squash==0&&mmio!=0)?1:0)&&case_data_sequence==(squash==0?2:0),"B4_MMIO_EXACT_EFFECTS");
      $display("CPU09_BACKLOG4_DEVICE_CELL key=%s memory_sequence=%0d device_effects=%0d",current,case_data_sequence,case_device);
      require(case_memory==(squash!=0?0:(alias_kind!=0?2:1)),"B4_CORE_BRANCH_MEMORY_BOUNDARY");
      if(squash!=0)require(physical.read(target_addr,8)==64'h8877665544332211&&physical.read(64'h10000000,8)==0,"B4_CORE_NO_SQUASHED_EFFECT");
      $display("CPU%02d_BACKLOG4_CORE_CELL key=%s checks=%0d events=%0d memory=%0d serial=%0d arithmetic=%0d irq=%0d",CPU,current,checks,events,case_memory,case_serial,case_younger,case_irq);cells++;
    end
  endtask
  task automatic performance;
    int profile;
    for(int workload=0;workload<5;workload++)begin
      case(workload)0:profile=8;1:profile=10;2:profile=11;3:profile=12;default:profile=14;endcase
      trace.delete();saved_memory.delete();
      for(int mode=0;mode<2;mode++)begin
        current=$sformatf("workload=%0d:baseline=%0d",workload,mode);schedule=new(profile,1);program_data=schedule;
        if(profile==10)begin
          empty_image();program_data.emit(ri(997,0,0,1));program_data.emit(ri(3,0,0,2));
          for(int k=0;k<8;k++)begin
            program_data.emit(rr(1,2,1,5,3));
            for(int n=0;n<20;n++)program_data.emit(ri(k*20+n,0,0,5+n));
            program_data.emit(rr(0,5,3,0,27));
          end
          program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);
        end
        target_addr=program_data.data_base;target_pc=0;young_pc=0;inject_irq=0;serial_baseline=mode!=0;max_delay=0;run_program();
        if(mode==0)begin
          first_cycles=clock_count;foreach(model.x[k])begin saved_x[k]=model.x[k];saved_f[k]=model.f[k];end
          foreach(model.memory.bytes[address])saved_memory[address]=model.memory.bytes[address];
        end else begin
          require(trace_index==trace.size(),"B4_CORE_SAME_WORK_COUNT");
          foreach(model.x[k])require(saved_x[k]==model.x[k]&&saved_f[k]==model.f[k],"B4_CORE_SAME_FINAL_REGISTERS");
          foreach(saved_memory[address])require(model.memory.get8(address)==saved_memory[address],"B4_CORE_SAME_FINAL_MEMORY");
          foreach(model.memory.bytes[address])require(saved_memory.exists(address)&&model.memory.bytes[address]==saved_memory[address],"B4_CORE_SAME_MEMORY_DOMAIN");
          require(clock_count>first_cycles,"B4_CORE_CONTROLLED_COST");
        end
        if(mode==0&&workload==1)begin
          if(CPU==10)require(physical_empty>0&&dbg.queue_full_stalls>0,"B4_CORE_PHYSICAL_LIMIT");
          else require(full_cycles>0&&dbg.max_occupancy==8&&dbg.queue_full_stalls>0,"B4_CORE_QUEUE_LIMIT");
        end
        $display("CPU%02d_BACKLOG4_PERFORMANCE workload=%0d baseline=%0d events=%0d cycles=%0d occupancy=%0d full_cycles=%0d physical_empty=%0d stalls=%0d trace=%0d",CPU,workload,mode,case_events,clock_count,dbg.max_occupancy,full_cycles,physical_empty,dbg.queue_full_stalls,trace.size());performance_cells++;
      end
    end
  endtask
  initial begin
    rst_n=0;active=0;done=0;busy=0;ready=0;response_valid=0;response='0;irq=0;clock_count=0;commit_ready=1;serial_baseline=0;
    checks=0;events=0;cells=0;performance_cells=0;current="startup";which="memory";golden=new();void'($value$plusargs("CASE=%s",which));mutate=$test$plusargs("MUTATE");
    if(which=="performance")performance();else if(CPU==9)store_matrix();else memory_matrix();
    require(!mutate,"B4_CORE_MUTATION");
    $display("CPU%02d_BACKLOG4_CORE_PASS cells=%0d performance=%0d checks=%0d events=%0d",CPU,cells,performance_cells,checks,events);$finish;
  end
endmodule
