`timescale 1ns/1ps
/* verilator lint_off DECLFILENAME */
// CPU6 is a two-hart processor system. The shared fabric remains independent
// of this wrapper so CPU7 can substitute two wider cores without a dependency
// from CPU6 back to CPU7.
module cpu06_backlog4_gated_core #(
  parameter logic [63:0] RESET_PC=64'h8000_0000,
  parameter int L1_LINES=16,
  parameter int L2_LINES=64
) (
  input logic clk_i,rst_ni,
  input logic [2:0] request_allow_i,response_allow_i,
  input logic [1:0][11:0] irq_i,
  input logic [63:0] time_i,
  input logic [1:0] hart_reset_i,quiesce_i,
  output logic [1:0] quiesce_done_o,quiesce_error_o,
  input logic dma_req_valid_i,
  output logic dma_req_ready_o,
  input cpu05_pkg::mem_req_t dma_req_i,
  output logic dma_rsp_valid_o,
  input logic dma_rsp_ready_i,
  output cpu05_pkg::mem_rsp_t dma_rsp_o,
  output logic mem_req_valid_o,
  input logic mem_req_ready_i,
  output cpu05_pkg::mem_req_t mem_req_o,
  input logic mem_rsp_valid_i,
  output logic mem_rsp_ready_o,
  input cpu05_pkg::mem_rsp_t mem_rsp_i,
  output cpu05_pkg::retire_t retire_o[2],
  output cpu05_pkg::csr_state_t csr_state_o[2],
  output logic [1:0] halted_o,msip_o,
  output cpu06_pkg::coherence_event_t event_o,
  output cpu06_pkg::cache_entry_t cache_o[2][L1_LINES],
  output logic [63:0] l2_hits_o,l2_misses_o,l2_writebacks_o
);
  logic [1:0] req_valid,req_ready,rsp_valid,rsp_ready,reservation_clear;
  cpu05_pkg::mem_req_t request[2];
  cpu05_pkg::mem_rsp_t response[2];
  logic [1:0][11:0] interrupts;
  logic [1:0] hart_was_running_q,previous_reset_q;
  always_comb begin
    interrupts=irq_i;
    interrupts[0][3]|=msip_o[0]; interrupts[1][3]|=msip_o[1];
  end
  for(genvar h=0;h<2;h++) begin: harts
    cpu06_hart #(.RESET_PC(RESET_PC),.HART_ID(64'(h))) cpu(
      .clk_i,.rst_ni(rst_ni&&!hart_reset_i[h]),.irq_i(interrupts[h]),.time_i,
      .req_valid_o(req_valid[h]),.req_ready_i(req_ready[h]&&request_allow_i[h]),.req_o(request[h]),
      .rsp_valid_i(rsp_valid[h]&&response_allow_i[h]),.rsp_ready_o(rsp_ready[h]),.rsp_i(response[h]),
      .reservation_clear_o(reservation_clear[h]),.retire_o(retire_o[h]),
      .csr_state_o(csr_state_o[h]),.halted_o(halted_o[h]));
  end
  cpu06_fabric #(.L1_LINES(L1_LINES),.L2_LINES(L2_LINES)) fabric(
    .clk_i,.rst_ni,.req_valid_i(req_valid&request_allow_i[1:0]),.req_ready_o(req_ready),.req_i(request),
    .rsp_valid_o(rsp_valid),.rsp_ready_i(rsp_ready&response_allow_i[1:0]),.rsp_o(response),
    .reservation_clear_i(reservation_clear|hart_reset_i),.quiesce_i,
    .quiesce_done_o,.quiesce_error_o,.snoop_pause_i(2'b00),
    .dma_req_valid_i(dma_req_valid_i&&request_allow_i[2]),.dma_req_ready_o,.dma_req_i,
    .dma_rsp_valid_o,.dma_rsp_ready_i(dma_rsp_ready_i&&response_allow_i[2]),.dma_rsp_o,
    .msip_o,.mem_req_valid_o,.mem_req_ready_i,.mem_req_o,.mem_rsp_valid_i,.mem_rsp_ready_o,
    .mem_rsp_i,.event_o,.cache_o,.l2_hits_o,.l2_misses_o,.l2_writebacks_o);
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin hart_was_running_q<=0; previous_reset_q<=hart_reset_i; end
    else begin
      for(int h=0;h<2;h++) begin
        if(!hart_reset_i[h]) hart_was_running_q[h]<=1;
`ifndef SYNTHESIS
        if(hart_was_running_q[h]&&hart_reset_i[h]&&!previous_reset_q[h])
          assert(quiesce_done_o[h]&&!quiesce_error_o[h])
            else $fatal(1,"CPU06_CORE_RESET_REQUIRES_DIRTY_QUIESCE");
`endif
      end
      previous_reset_q<=hart_reset_i;
    end
  end
endmodule

`timescale 1ns/1ps
module cpu06_backlog4_stress_boot_tb;
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu06_pkg::*;
  import cpu06_ref_pkg::*;
  import cpu06_program_pkg::*;
  /* verilator lint_off BLKSEQ */
  localparam int CACHE_LINES=4;
  bit clk;initial begin clk=0;forever #5 clk=~clk;end
  logic rst_n=0;
  logic [1:0][11:0] irq;
  logic [63:0] time_value;
  logic [1:0] hart_reset,quiesce,quiesce_done,quiesce_error,halted,msip;
  logic mem_req_valid,mem_req_ready,mem_rsp_valid,mem_rsp_ready;
  mem_req_t mem_req,pending_request;
  mem_rsp_t mem_rsp;
  retire_t retire[2];csr_state_t csr_state[2];
  coherence_event_t ev;
  cache_entry_t cache_state[2][CACHE_LINES];
  logic [63:0] l2_hits,l2_misses,l2_writebacks;
  logic dma_valid,dma_ready,dma_rsp_valid;
  mem_req_t dma_request;mem_rsp_t dma_response;
  logic[2:0] delivery_allow,manual_allow,response_allow;
  logic[1:0] freeze_enable;
  int stage_case,sharing_case,case_count,total_events,total_memory,total_checks,accept_count;
  bit corrupt_grant,corrupt_stage,corrupt_response;
  logic[63:0] pattern_address[2];
  localparam logic[63:0] EXTENSION=BASE+64'h1000,FINISH_LOOP0=BASE+64'h2000,FINISH_LOOP1=BASE+64'h2400,PATTERN=BASE+64'h7300;
  bit owner_valid;int owner_id;mem_req_t owner_request;
  rv64_memory physical,architecture,coherent_bytes;
  rv64_model reference_model[2];coherent_model ledger;
  typedef struct packed {logic valid;logic [63:0] serial,address,value;logic sc_success;} memory_ticket_t;
  memory_ticket_t ticket[2];
  logic [63:0] last_memory_retirement;
  bit have_memory_retirement;
  bit pending;
  int unsigned delay_count,seed=1,max_delay=7,iterations=16;
  int unsigned cycles,checks,events,hart_events[2],memory_events,interrupts,user_ecalls;
  int unsigned sfences,ifences,ptw_requests,external_requests;
  logic [3:0] modes[2];
  bit finished,restart_phase;
  int unsigned warm_resets,dirty_quiesces,peer_progress;
  cpu06_backlog4_gated_core #(.RESET_PC(BASE),.L1_LINES(CACHE_LINES),.L2_LINES(8)) dut(
    .request_allow_i(delivery_allow),.response_allow_i(response_allow),
    .clk_i(clk),.rst_ni(rst_n),.irq_i(irq),.time_i(time_value),.hart_reset_i(hart_reset),
    .quiesce_i(quiesce),.quiesce_done_o(quiesce_done),.quiesce_error_o(quiesce_error),
    .dma_req_valid_i(dma_valid),.dma_req_ready_o(dma_ready),.dma_req_i(dma_request),
    .dma_rsp_valid_o(dma_rsp_valid),.dma_rsp_ready_i(1'b1),.dma_rsp_o(dma_response),
    .mem_req_valid_o(mem_req_valid),.mem_req_ready_i(mem_req_ready),.mem_req_o(mem_req),
    .mem_rsp_valid_i(mem_rsp_valid),.mem_rsp_ready_o(mem_rsp_ready),.mem_rsp_i(mem_rsp),
    .retire_o(retire),.csr_state_o(csr_state),.halted_o(halted),.msip_o(msip),
    .event_o(ev),.cache_o(cache_state),.l2_hits_o(l2_hits),.l2_misses_o(l2_misses),.l2_writebacks_o(l2_writebacks));
  assign time_value=64'(cycles);
  always @(negedge clk) mem_req_ready=rst_n&&!pending&&!mem_rsp_valid&&
    (max_delay==0||cycles%7!=2);
  task automatic require(input bit condition,input string why);
    checks++;if(!condition)$fatal(1,"CPU06_B4_BOOT_ORACLE %s",why);
  endtask
  function automatic bit wanted_data(input int h);
    logic[63:0] pc;
    if(!rst_n||hart_reset[h])return 0;
    pc=reference_model[h].pc;
    if(!dut.req_valid[h]||dut.request[h].instruction||dut.request[h].addr!=pattern_address[h])return 0;
    if(stage_case<2)return pc>=EXTENSION&&pc<EXTENSION+512;
    if(stage_case==2)return pc>=S_COMMON&&pc<HART0;
    return (pc>=FINISH_LOOP0&&pc<FINISH_LOOP0+512)||(pc>=FINISH_LOOP1&&pc<FINISH_LOOP1+512);
  endfunction
  always_comb begin
    delivery_allow=manual_allow;
    for(int h=0;h<2;h++)if(freeze_enable[h]&&wanted_data(h))delivery_allow[h]=0;
  end
  task automatic pattern_operation(input rv64_memory memory,ref bit[63:0] pc,input int sharing);
    if(sharing==3)begin
      emit(memory,pc,b_type(12,11,0,0));
      emit(memory,pc,i_type(0,22,3,7,7'h03));emit(memory,pc,ref_jump(8,0));
    end
    emit(memory,pc,(6<<20)|(22<<15)|(3<<12)|(7<<7)|32'h2f);
  endtask
  task automatic load_stress_image(input rv64_memory memory,input int sharing);
    bit[63:0] pc,loop_pc;
    load_image(memory,int'(iterations));
    memory.write(BASE,{32'b0,ref_jump(int'(EXTENSION-BASE),0)},4);
    pc=EXTENSION;
    emit(memory,pc,csr('hf14,0,11,2));emit(memory,pc,i_type(1,0,0,20));emit(memory,pc,i_type(31,20,1,20));
    pointer(memory,pc,22,'h7300);
    if(sharing<2)begin emit(memory,pc,i_type(sharing==0?4:3,11,1,23));emit(memory,pc,r_type(23,22,22));end
    emit(memory,pc,i_type(8,0,0,5));emit(memory,pc,i_type(1,0,0,6));loop_pc=pc;
    pattern_operation(memory,pc,sharing);emit(memory,pc,i_type(-1,5,0,5));emit(memory,pc,b_type(int'(loop_pc-pc),5,0,1));
    emit(memory,pc,ref_jump(int'(BASE+4-pc),0));
    pc=S_COMMON;emit(memory,pc,i_type(int'(iterations),0,0,5));emit(memory,pc,i_type(1,0,0,6));loop_pc=pc;
    pattern_operation(memory,pc,sharing);emit(memory,pc,i_type(-1,5,0,5));emit(memory,pc,b_type(int'(loop_pc-pc),5,0,1));
    emit(memory,pc,b_type(int'(HART1-pc),11,0,1));emit(memory,pc,ref_jump(int'(HART0-pc),0));
    for(int h=0;h<2;h++)begin
      pc=h==0?FINISH0:FINISH1;emit(memory,pc,ref_jump(int'((h==0?FINISH_LOOP0:FINISH_LOOP1)-pc),0));
      pc=h==0?FINISH_LOOP0:FINISH_LOOP1;
      emit(memory,pc,i_type(8,0,0,5));emit(memory,pc,i_type(1,0,0,6));loop_pc=pc;
      pattern_operation(memory,pc,sharing);emit(memory,pc,i_type(-1,5,0,5));emit(memory,pc,b_type(int'(loop_pc-pc),5,0,1));
      if(sharing==3&&h==1)begin
        emit(memory,pc,i_type(16+int'(iterations),0,0,8));loop_pc=pc;
        emit(memory,pc,i_type(0,22,3,7,7'h03));emit(memory,pc,b_type(int'(loop_pc-pc),7,8,6));
      end
      emit(memory,pc,i_type(1,0,0,5));emit(memory,pc,s_type(24+8*h,5,21));
      emit(memory,pc,32'h10500073);emit(memory,pc,ref_jump(-4,0));
    end
  endtask
  always @(posedge clk)begin
    if(!rst_n)begin cycles=0;pending=0;mem_rsp_valid<=0;mem_rsp<='0;owner_valid=0;end
    else begin
      cycles++;
      for(int h=0;h<3;h++)begin
        bit accepted,responded;
        accepted=h==2?(dma_valid&&dma_ready):(dut.req_valid[h]&&dut.req_ready[h]&&delivery_allow[h]);
        responded=h==2?(dma_rsp_valid&&response_allow[2]):(dut.rsp_valid[h]&&dut.rsp_ready[h]&&response_allow[h]);
        if(accepted)begin
          require(!owner_valid,"CPU06_B4_BOOT_OWNER single globally accepted owner");
          owner_valid=1;owner_id=h;owner_request=h==2?dma_request:dut.request[h];accept_count++;
        end
        if(responded)begin
          require(owner_valid&&owner_id==h,"CPU06_B4_BOOT_OWNER response drains its accepted owner");owner_valid=0;
        end
      end
      if(cycles>500000)$fatal(1,"CPU06_CORE_WATCHDOG events=%0d pc0=%h pc1=%h",events,reference_model[0].pc,reference_model[1].pc);
      if(mem_rsp_valid&&mem_rsp_ready)mem_rsp_valid<=0;
      if(mem_req_valid&&mem_req_ready)begin
        pending_request=mem_req;pending=1;
        delay_count=max_delay==0?0:(cycles*7+seed)%(max_delay+1);
        external_requests++;
      end else if(pending&&!mem_rsp_valid)begin
        if(delay_count!=0)delay_count--;
        else begin
          mem_rsp<='0;mem_rsp.id<=pending_request.id;
          mem_rsp.error<=!((pending_request.addr>=BASE&&pending_request.addr<BASE+64'h10000)||(pending_request.addr>=DMA_BASE&&pending_request.addr<DMA_LIMIT));
          mem_rsp.rdata<=physical.read(pending_request.addr&~64'd7);
          if(pending_request.kind==MEM_WRITE&&((pending_request.addr>=BASE&&pending_request.addr<BASE+64'h10000)||(pending_request.addr>=DMA_BASE&&pending_request.addr<DMA_LIMIT)))
            physical.masked_write(pending_request.addr,pending_request.wdata,pending_request.wstrb);
          mem_rsp_valid<=1;pending=0;
        end
      end
      for(int h=0;h<2;h++)begin
        bit [11:0] pins;
        pins=irq[h];pins[3]|=msip[h];
        if(!hart_reset[h])reference_model[h].tick(time_value,pins);
      end
      #1;
      if(ev.valid)begin
        string problem;
        bit [63:0] expected_old;
        bit success;
        int h;
        h=int'(ev.master);expected_old=coherent_bytes.read(ev.request.addr&~64'd7);
        success=0;
        if(h<2)success=ledger.reserved[h]&&ledger.address[h]==ev.request.addr&&ledger.size[h]==ev.request.size;
        problem=ledger.observe(ev);
        require(problem=="",problem);
        if(h<2&&!ev.request.instruction)begin
          if(ev.request.kind==MEM_READ&&ev.request.addr>=ROOT_TABLE&&ev.request.addr<RECORD)ptw_requests++;
          else begin
            require(!ticket[h].valid,"memory operation retires before next same-hart operation");
            ticket[h].valid=1;ticket[h].serial=ev.serial;ticket[h].address=ev.request.addr;
            ticket[h].value=expected_old;ticket[h].sc_success=success;
          end
        end
      end
      for(int h=0;h<2;h++)begin
        if(dut.reservation_clear[h]||hart_reset[h])ledger.reserved[h]=0;
        if(retire[h].valid)begin
          string mismatch;
          if(retire[h].mem_valid)begin
            require(ticket[h].valid&&ticket[h].address==retire[h].mem_addr,"retired memory owns serialized transaction");
            require(!have_memory_retirement||ticket[h].serial>last_memory_retirement,"SC fabric memory-retirement order");
            last_memory_retirement=ticket[h].serial;have_memory_retirement=1;
            reference_model[h].bus_result_valid=1;reference_model[h].bus_result=ticket[h].value;
            reference_model[h].bus_sc_success=ticket[h].sc_success;
            ticket[h].valid=0;memory_events++;
          end
          mismatch=reference_model[h].check(retire[h]);
          require(mismatch=="",$sformatf("hart=%0d %s",h,mismatch));
          events++;hart_events[h]++;modes[h][retire[h].privilege]=1;
          if(retire[h].trap)begin
            if(retire[h].interrupt_taken)begin
              interrupts++;require((restart_phase||h==1)&&retire[h].cause==64'h8000000000000003,"expected machine software IPI");
            end else begin
              user_ecalls++;require(retire[h].privilege==PRIV_U&&retire[h].cause==8,"expected delegated user ECALL");
            end
          end
          if(retire[h].insn==32'h12000073)sfences++;
          if(retire[h].insn==32'h0000100f)ifences++;
        end
        for(int n=0;n<CACHE_LINES;n++)begin
          string problem;
          problem=ledger.check_entry(cache_state[h][n]);require(problem=="",problem);
          for(int m=0;m<CACHE_LINES;m++)begin
            problem=ledger.check_pair(cache_state[h][n],cache_state[1-h][m]);require(problem=="",problem);
          end
        end
      end
      if(!finished&&halted==2'b11&&coherent_bytes.read(RECORD+24)==1&&coherent_bytes.read(RECORD+32)==1)finished=1;
    end
  end
  task automatic wait_frozen(input int h);
    int timeout;timeout=0;
    while(!wanted_data(h)&&timeout<100000)begin @(negedge clk);timeout++;end
    require(timeout<100000,$sformatf("boot milestone data request reached stage=%0d hart=%0d pc=%h",stage_case,h,reference_model[h].pc));
  endtask
  task automatic stage_witness;
    int observed;
    // Classify the observed milestone from reset, actual privilege and the
    // independently stepped architectural PCs, without using stage_case.
    observed=-1;
    if(!hart_reset[0]&&csr_state[0].privilege==PRIV_M&&
       reference_model[0].pc>=EXTENSION&&reference_model[0].pc<EXTENSION+512)begin
      if(hart_reset[1])observed=0;
      else if(csr_state[1].privilege==PRIV_M&&reference_model[1].pc>=EXTENSION&&
              reference_model[1].pc<EXTENSION+512)observed=1;
    end
    if(hart_reset==0&&csr_state[0].privilege==PRIV_S&&csr_state[1].privilege==PRIV_S)begin
      if(reference_model[0].pc>=S_COMMON&&reference_model[0].pc<HART0&&
         reference_model[1].pc>=S_COMMON&&reference_model[1].pc<HART0)observed=2;
      if(reference_model[0].pc>=FINISH_LOOP0&&reference_model[0].pc<FINISH_LOOP0+512&&
         reference_model[1].pc>=FINISH_LOOP1&&reference_model[1].pc<FINISH_LOOP1+512)observed=3;
    end
    if(corrupt_stage)observed=(observed+1)%4;
    if(stage_case==0)require(hart_reset[1]&&csr_state[0].privilege==PRIV_M&&wanted_data(0),"CPU06_B4_BOOT_STAGE secondary reset and primary M milestone");
    else begin
      require(!hart_reset[0]&&!hart_reset[1]&&wanted_data(0)&&wanted_data(1),"CPU06_B4_BOOT_STAGE both actual harts at milestone");
      require(csr_state[0].privilege==(stage_case==1?PRIV_M:PRIV_S)&&csr_state[1].privilege==(stage_case==1?PRIV_M:PRIV_S),"CPU06_B4_BOOT_STAGE independently expected privilege");
    end
    require(observed==stage_case,"CPU06_B4_BOOT_STAGE observed milestone corruption");
    if(stage_case==3)require(interrupts==1&&coherent_bytes.read(RECORD+16)==1&&ifences>=2&&sfences>=2,"CPU06_B4_BOOT_STAGE acknowledged real remote IPI before post-IPI work");
  endtask
  task automatic boot_case(input int stage,offered,winner,sharing);
    int prime,watchdog,observed,raw_mask,before_accept,blocked;
    logic[63:0] total_per_hart;mem_rsp_t held,observation;
    @(negedge clk);rst_n=0;stage_case=stage;sharing_case=sharing;irq=0;hart_reset=stage==0?2'b10:0;quiesce=0;
    manual_allow=3'b011;response_allow=3'b111;freeze_enable=stage==0?2'b01:2'b11;
    dma_valid=1;dma_request='0;dma_request.kind=MEM_READ;dma_request.addr=DMA_BASE+128;dma_request.size=3;dma_request.id=16'hfff0;
    checks=0;events=0;memory_events=0;interrupts=0;user_ecalls=0;sfences=0;ifences=0;ptw_requests=0;external_requests=0;
    have_memory_retirement=0;last_memory_retirement=0;finished=0;restart_phase=0;accept_count=0;
    physical=new();architecture=new();coherent_bytes=new();
    load_stress_image(physical,sharing);load_stress_image(architecture,sharing);load_stress_image(coherent_bytes,sharing);
    ledger=new(coherent_bytes);
    for(int h=0;h<2;h++)begin
      pattern_address[h]=PATTERN+(sharing==0?64'(h)*16:sharing==1?64'(h)*8:0);
      reference_model[h]=new(architecture);reference_model[h].reset(BASE,64'(h));
      hart_events[h]=0;modes[h]=0;ticket[h]='0;
    end
    repeat(4)@(negedge clk);rst_n=1;
    wait_frozen(0);if(stage!=0)wait_frozen(1);stage_witness();
    manual_allow=0;freeze_enable=0;watchdog=0;
    while(owner_valid&&watchdog<10000)begin @(negedge clk);watchdog++;end
    require(!owner_valid,"pre-probe architectural work drained");
    prime=(winner+2)%3;if(stage==0&&prime==1)prime=0;
    manual_allow=3'(1<<prime);
    do @(posedge clk);while(!(prime==2?dma_ready:dut.req_ready[prime]));
    @(negedge clk);
    if(prime==2)begin
      dma_valid=0;manual_allow=0;
      while(owner_valid)@(negedge clk);
      dma_request.id++;dma_valid=1;
    end else begin
      freeze_enable[prime]=1;wait_frozen(prime);manual_allow=0;freeze_enable=0;
    end
    stage_witness();raw_mask=int'({dma_valid,dut.req_valid});blocked=raw_mask&~offered;
    require(raw_mask==(stage==0?5:7),"all reachable raw masters actually offer requests");
    require((offered&raw_mask)==offered&&(offered&(1<<winner))!=0,"offered mask and requested winner are reachable");
    response_allow=0;manual_allow=3'(offered);
    do @(posedge clk);while(!(dma_ready||dut.req_ready!=0));
    observed=dma_ready?2:dut.req_ready[1]?1:0;if(corrupt_grant)observed=(observed+1)%3;
    require(observed==winner&&$countones({dma_ready,dut.req_ready})==1,"CPU06_B4_BOOT_GRANT measured eligible RR winner");
    @(negedge clk);manual_allow[winner]=0;if(winner==2)dma_valid=0;
    before_accept=accept_count;watchdog=0;
    while(!(winner==2?dma_rsp_valid:dut.rsp_valid[winner])&&watchdog<10000)begin @(negedge clk);watchdog++;end
    require(watchdog<10000,"selected live boot transaction produced a held response");
    held=winner==2?dma_response:dut.response[winner];
    repeat(7)begin
      @(negedge clk);observation=winner==2?dma_response:dut.response[winner];if(corrupt_response)observation.id^=1;
      require((winner==2?dma_rsp_valid:dut.rsp_valid[winner])&&observation==held,"CPU06_B4_BOOT_STABILITY held actual hart response");
      require(owner_valid&&accept_count==before_accept&&dut.req_ready==0&&!dma_ready,"CPU06_B4_BOOT_OWNER blocked competitors cannot bypass held owner");
      for(int h=0;h<2;h++)if(h!=winner&&(raw_mask&(1<<h))!=0)require(wanted_data(h),"unaccepted actual hart request remains at its boot milestone");
    end
    response_allow=3'b111;manual_allow=3'b011;freeze_enable=0;
    if((offered&4)!=0&&winner!=2)begin
      manual_allow[2]=1;do @(posedge clk);while(!dma_ready);@(negedge clk);dma_valid=0;manual_allow[2]=0;
    end else dma_valid=0;
    if(stage==0)hart_reset[1]=0;
    watchdog=0;while(!finished&&watchdog<200000)begin @(negedge clk);watchdog++;end
    require(finished&&watchdog<200000,"both actual harts completed synchronized boot and sharing work");
    total_per_hart=64'(16+iterations);
    if(sharing<2)begin
      require(coherent_bytes.read(pattern_address[0])==total_per_hart&&coherent_bytes.read(pattern_address[1])==total_per_hart,"private or false-shared per-hart work preserved");
    end else require(coherent_bytes.read(PATTERN)==(sharing==2?2*total_per_hart:total_per_hart),"shared atomic or producer-consumer work preserved");
    require(coherent_bytes.read(OLD_DATA+64'h110)==7&&coherent_bytes.read(OLD_DATA+64'h118)==11,"secondary observed original code/mapping");
    require(coherent_bytes.read(NEW_DATA+64'h100)==9&&coherent_bytes.read(NEW_DATA+64'h108)==99,"primary observed synchronized remap/code");
    require(coherent_bytes.read(NEW_DATA+64'h110)==9&&coherent_bytes.read(NEW_DATA+64'h118)==99,"secondary observed acknowledged remote updates");
    require(modes[0]==4'b1011&&modes[1]==4'b1011&&interrupts==1&&user_ecalls==3&&sfences>=2&&ifences>=2,"real M/S/U boot, IPI and synchronization milestones");
    require(!ticket[0].valid&&!ticket[1].valid&&!owner_valid,"all architectural and coherent owners drained at finish");
    total_events+=int'(events);total_memory+=int'(memory_events);total_checks+=int'(checks);case_count++;
    $display("CPU06_B4_BOOT_CELL stage=%0d offered=%0d blocked=%0d winner=%0d sharing=%0d raw=%0d hart0=%0d hart1=%0d interrupts=%0d",stage,offered,blocked,winner,sharing,raw_mask,hart_events[0],hart_events[1],interrupts);
  endtask
  initial begin
    int only_stage;
    rst_n=0;irq=0;hart_reset=0;manual_allow=0;response_allow=0;freeze_enable=0;dma_valid=0;dma_request='0;
    iterations=4;seed=1;max_delay=7;case_count=0;total_events=0;total_memory=0;total_checks=0;only_stage=-1;
    corrupt_grant=$test$plusargs("CORRUPT_BOOT_GRANT");corrupt_stage=$test$plusargs("CORRUPT_BOOT_STAGE");corrupt_response=$test$plusargs("CORRUPT_BOOT_RESPONSE");
    void'($value$plusargs("STAGE=%d",only_stage));
    for(int stage=0;stage<4;stage++)if(only_stage<0||stage==only_stage)
      for(int offered=1;offered<8;offered++)if(stage!=0||(offered&2)==0)
      for(int winner=0;winner<3;winner++)if((offered&(1<<winner))!=0)
      for(int sharing=0;sharing<4;sharing++)boot_case(stage,offered,winner,sharing);
    $display("CPU06_B4_BOOT_PASS cells=%0d events=%0d memory=%0d checks=%0d",case_count,total_events,total_memory,total_checks);$finish;
  end
endmodule
