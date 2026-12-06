`timescale 1ns/1ps
// Execute the unchanged CPU5 architectural corpus through the actual CPU6
// two-hart wrapper, private MSI L1s, shared L2 and external-memory transport.
module cpu06_inherited_tb;
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu05_program_pkg::*;
  import cpu06_pkg::*;
  import cpu06_ref_pkg::*;
  localparam int L1_LINES=16;
  localparam logic[63:0] RESET_PC=64'h80000000;
  logic clk,rst_n=0;initial begin clk=0;forever #5 clk=~clk;end
  logic[1:0] hart_reset,quiesce_done,quiesce_error,halted,msip;
  logic[63:0] time_value,l2_hits,l2_misses,l2_writebacks;
  logic mem_valid,mem_ready,mem_rsp_valid,mem_rsp_ready;
  mem_req_t mem_request,pending_request;mem_rsp_t mem_response;
  retire_t retired[2];csr_state_t csrs[2];coherence_event_t event_record;
  cache_entry_t entries[2][L1_LINES];
  program_image image;
  rv64_memory physical,architectural,coherent_bytes;
  rv64_model reference_model;
  coherent_model coherent;
  fp_vectors golden;
  typedef struct packed {
    bit valid;logic[63:0] serial,address,value;logic sc_success;
    mem_kind_t kind;logic[2:0] size;logic[15:0] id;
  } ticket_t;
  ticket_t ticket;
  // A noninclusive shared L2 may legally write an older version while a private
  // M owner retains newer bytes. Accept only versions established independently
  // by serialized architectural writes; do not demand backing memory be newest.
  typedef bit[63:0] version_list_t[$];
  version_list_t history[longint unsigned];
  bit pending,active,done;
  int delay_count,selected_hart,seed=1,max_delay=7,random_state;
  int unsigned epoch_cycles,epochs,events,bus_checks,checks,cache_checks,writeback_checks;
  int unsigned hart_epochs[2],hart_events[2],profiles[2][8],fp_epochs,compressed_epochs,fault_epochs,hartid_reads;
  int unsigned memory_events,coherence_events,atomics,sc_successes,sc_failures,held_hart_checks;
  int unsigned fp_events,compressed_events,trap_events,final_byte_checks;
  logic[22:0] case_mask[2];logic[4:0] rounding_mask[2];logic[5:0] fault_mask[2];
  cpu06_core #(.RESET_PC(RESET_PC),.L1_LINES(L1_LINES),.L2_LINES(64)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i(24'b0),.time_i(time_value),.hart_reset_i(hart_reset),.quiesce_i(2'b0),
    .quiesce_done_o(quiesce_done),.quiesce_error_o(quiesce_error),
    .dma_req_valid_i(1'b0),.dma_req_ready_o(),.dma_req_i('0),.dma_rsp_valid_o(),.dma_rsp_ready_i(1'b1),.dma_rsp_o(),
    .mem_req_valid_o(mem_valid),.mem_req_ready_i(mem_ready),.mem_req_o(mem_request),
    .mem_rsp_valid_i(mem_rsp_valid),.mem_rsp_ready_o(mem_rsp_ready),.mem_rsp_i(mem_response),
    .retire_o(retired),.csr_state_o(csrs),.halted_o(halted),.msip_o(msip),.event_o(event_record),.cache_o(entries),
    .l2_hits_o(l2_hits),.l2_misses_o(l2_misses),.l2_writebacks_o(l2_writebacks));
  function automatic int random_delay();
    random_state^=random_state<<13;random_state^=random_state>>17;random_state^=random_state<<5;
    return max_delay==0?0:int'($unsigned(random_state)%32'(max_delay+1));
  endfunction
  task automatic require(input bit condition,input string id,input string detail);
    checks++;if(!condition)$fatal(1,"%s hart=%0d profile=%0d cycle=%0d %s",id,selected_hart,image.profile,epoch_cycles,detail);
  endtask
  task automatic remember(input bit[63:0] address,value);
    bit found;found=0;
    foreach(history[address][n])if(history[address][n]==value)found=1;
    if(!found)history[address].push_back(value);
  endtask
  task automatic check_caches();
    string problem;
    for(int h=0;h<2;h++)for(int i=0;i<L1_LINES;i++)begin
      problem=coherent.check_entry(entries[h][i]);require(problem=="","CPU06_INHERITED_PRIVATE_BYTES",problem);cache_checks++;
      if(hart_reset[h])require(entries[h][i].state==MSI_I,"CPU06_INHERITED_HELD_CACHE","held hart acquired a private line");
      for(int j=0;j<L1_LINES;j++)begin
        problem=coherent.check_pair(entries[h][i],entries[1-h][j]);require(problem=="","CPU06_INHERITED_PERMISSION",problem);cache_checks++;
      end
    end
  endtask
  always @(posedge clk)begin
    if(!rst_n)begin pending=0;mem_response='0;delay_count=0;time_value=0;epoch_cycles=0;ticket='0;end
    else if(active)begin
      time_value++;epoch_cycles++;reference_model.tick(time_value);
      if(mem_valid&&mem_ready)begin
        bit known_version;
        logic[63:0] address,mask;
        require(!pending,"CPU06_INHERITED_LOWER_OWNER","duplicate physical request while outstanding");
        pending_request=mem_request;pending=1;delay_count=random_delay();
        mem_response='0;mem_response.id=mem_request.id;mem_response.error=physical.fault(mem_request.addr,8);
        if(mem_request.kind==MEM_READ)mem_response.rdata=physical.read(mem_request.addr&~64'd7);
        else begin
          require(mem_request.kind==MEM_WRITE,"CPU06_INHERITED_SERIALIZATION","atomic escaped the coherent fabric/L2");
          address=mem_request.addr&~64'd7;mask=0;for(int b=0;b<8;b++)if(mem_request.wstrb[b])mask[b*8+:8]=8'hff;
          known_version=0;
          foreach(history[address][n])if((history[address][n]&mask)==(mem_request.wdata&mask))known_version=1;
          require(known_version,"CPU06_INHERITED_WRITEBACK_VERSION", $sformatf("writeback address=%h data=%h mask=%h current=%h backing=%h versions=%0d",address,mem_request.wdata,mask,coherent_bytes.read(address),physical.read(address),history[address].size()));writeback_checks++;
        end
        bus_checks++;
      end
      if(mem_rsp_valid&&mem_rsp_ready)begin
        require(pending&&mem_response.id==pending_request.id,"CPU06_INHERITED_LOWER_OWNER","physical response lifetime/id");
        if(!mem_response.error&&pending_request.kind==MEM_WRITE)physical.masked_write(pending_request.addr,pending_request.wdata,pending_request.wstrb);
        pending=0;
      end
      #1;
      require(!retired[1-selected_hart].valid&&csrs[1-selected_hart].privilege==PRIV_M&&csrs[1-selected_hart].minstret==0,
        "CPU06_INHERITED_HELD_HART","inactive hart must remain reset with no retirement");held_hart_checks++;
      if(event_record.valid)begin
        string problem;bit[63:0] old_word;bit expected_sc;int h;
        h=int'(event_record.master);old_word=coherent_bytes.read(event_record.request.addr&~64'd7);
        expected_sc=coherent.reserved[selected_hart]&&coherent.address[selected_hart]==event_record.request.addr&&coherent.size[selected_hart]==event_record.request.size;
        require(h==selected_hart,"CPU06_INHERITED_EVENT_HART","held hart or disabled DMA generated a transaction");
        // A dirty victim writes both halves of its 16-byte line, including an
        // untouched neighbor with no direct architectural access. Establish
        // both initial word versions from the independent coherent memory.
        remember(event_record.request.addr&~64'd15,coherent_bytes.read(event_record.request.addr&~64'd15));
        remember((event_record.request.addr&~64'd15)+8,coherent_bytes.read((event_record.request.addr&~64'd15)+8));
        problem=coherent.observe(event_record);
        require(problem=="","CPU06_INHERITED_COHERENT_MODEL",problem);coherence_events++;
        remember(event_record.request.addr&~64'd7,coherent_bytes.read(event_record.request.addr&~64'd7));
        if(event_record.request.kind==MEM_AMO)atomics++;
        if(event_record.request.kind==MEM_SC)begin if(expected_sc)sc_successes++;else sc_failures++;end
        if(!event_record.request.instruction)begin
          require(!ticket.valid,"CPU06_INHERITED_TICKET_OWNER","a second architectural memory operation appeared before retirement");
          ticket.valid=1;ticket.serial=event_record.serial;ticket.address=event_record.request.addr;ticket.value=old_word;
          ticket.sc_success=expected_sc;ticket.kind=event_record.request.kind;ticket.size=event_record.request.size;ticket.id=event_record.request.id;
        end
      end
      for(int h=0;h<2;h++)if(dut.reservation_clear[h]||hart_reset[h])coherent.reserved[h]=0;
      if(retired[selected_hart].valid)begin
        string problem;retire_t r;
        r=retired[selected_hart];
        if(r.mem_valid)begin
          require(ticket.valid&&ticket.address==r.mem_addr,"CPU06_INHERITED_TICKET_OWNER","retired memory lacks its exact serialized address");
          reference_model.bus_result_valid=1;reference_model.bus_result=ticket.value;reference_model.bus_sc_success=ticket.sc_success;
          ticket.valid=0;memory_events++;
        end
        problem=reference_model.check(r);
        require(problem=="","CPU06_INHERITED_ISA",problem);events++;hart_events[selected_hart]++;
        if(r.fp_write||r.fflags!=0)fp_events++;
        if(r.insn[1:0]!=2'b11)compressed_events++;
        if(r.insn[6:0]==7'h73&&r.insn[31:20]==12'hf14&&!r.trap)begin
          require(r.rd_write&&r.rd_data==64'(selected_hart),"CPU06_INHERITED_MHARTID","actual core must expose its own hart identity");hartid_reads++;
        end
        if(r.trap)begin
          require(r.pc==image.finish_pc&&r.cause==image.finish_cause,"CPU06_INHERITED_PRECISE_TRAP","unexpected early trap");
          require(!ticket.valid,"CPU06_INHERITED_PRECISE_TRAP","terminal trap left an unretired data operation");trap_events++;done=1;
        end
      end
      if(event_record.valid||retired[selected_hart].valid)check_caches();
    end
  end
  always @(negedge clk)begin
    if(!rst_n||!active)begin mem_ready=0;mem_rsp_valid=0;end
    else begin
      mem_ready=!pending&&random_delay()%3!=1;
      if(pending&&delay_count>0)delay_count--;
      mem_rsp_valid=pending&&delay_count==0;
    end
  end
  task automatic run_case(input int hart,profile,variant,case_number);
    int watchdog;bit[63:0] address;
    @(negedge clk);rst_n=0;active=0;done=0;selected_hart=hart;hart_reset=hart==0?2'b10:2'b01;
    image=new(profile,32'(variant));physical=new();architectural=new();coherent_bytes=new();history.delete();
    foreach(image.memory.bytes[a])begin
      physical.bytes[a]=image.memory.bytes[a];architectural.bytes[a]=image.memory.bytes[a];coherent_bytes.bytes[a]=image.memory.bytes[a];
    end
    foreach(image.memory.bytes[a])begin address=a&~64'd7;remember(address,coherent_bytes.read(address));end
    coherent=new(coherent_bytes);reference_model=new(architectural,golden);reference_model.reset(RESET_PC,64'(hart));
    repeat(4)@(negedge clk);rst_n=1;active=1;watchdog=0;
    while(!done&&watchdog<150000)begin @(negedge clk);watchdog++;end
    require(done,"CPU06_INHERITED_TIMEOUT",$sformatf("pc=%h",reference_model.pc));active=0;
    // Architectural and globally serialized memories are different objects;
    // compare both key sets so an unexpected new byte cannot hide in one model.
    foreach(architectural.bytes[a])begin
      require(architectural.get8(a)==coherent_bytes.get8(a),"CPU06_INHERITED_FINAL_MEMORY","retired and coherent bytes differ");final_byte_checks++;
    end
    foreach(coherent_bytes.bytes[a])begin
      require(architectural.get8(a)==coherent_bytes.get8(a),"CPU06_INHERITED_FINAL_MEMORY","coherent byte absent or different in architectural memory");final_byte_checks++;
    end
    epochs++;hart_epochs[hart]++;profiles[hart][profile]++;case_mask[hart][case_number]=1;
    if(profile==4)begin fp_epochs++;rounding_mask[hart][variant%5]=1;end
    if(profile==3)compressed_epochs++;
    if(profile==7)begin fault_epochs++;fault_mask[hart][variant%6]=1;end
    $display("CPU06_INHERITED_CASE hart=%0d profile=%0d variant=%0d case=%0d cycles=%0d",hart,profile,variant,case_number,watchdog);
  endtask
  initial begin
    int case_number;
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));
    if($test$plusargs("NO_STALLS"))max_delay=0;
    random_state=seed==0?1:seed;golden=new();hart_reset=2'b11;pending=0;active=0;done=0;mem_ready=0;mem_rsp_valid=0;
    for(int h=0;h<2;h++)begin
      case_number=0;
      for(int profile=0;profile<8;profile++)for(int n=0;n<(profile==7?6:(profile==4?5:2));n++)begin
        run_case(h,profile,seed+n,case_number);case_number++;
      end
    end
    for(int h=0;h<2;h++)begin
      require(hart_epochs[h]==23&&case_mask[h]==23'h7fffff,"CPU06_INHERITED_CORPUS_CLOSURE","all unchanged canonical cases executed on each actual hart");
      require(rounding_mask[h]==5'h1f&&fault_mask[h]==6'h3f,"CPU06_INHERITED_CORPUS_CLOSURE","all rounding and terminal fault variants");
      for(int p=0;p<8;p++)require(profiles[h][p]==32'(p==7?6:(p==4?5:2)),"CPU06_INHERITED_PROFILE_CLOSURE","exact profile count per hart");
    end
    require(events>1000&&memory_events>100&&fp_events>100&&compressed_events>0&&hartid_reads==4&&atomics>0&&sc_successes>0&&sc_failures>0&&writeback_checks>0,
      "CPU06_INHERITED_NONVACUOUS","actual integer/FP/compressed/CSR/atomic/coherent-writeback work");
    $display("CPU06_INHERITED_PASS epochs=%0d hart0_epochs=%0d hart1_epochs=%0d case_mask0=%0d case_mask1=%0d rounding_mask0=%0d rounding_mask1=%0d fault_mask0=%0d fault_mask1=%0d events=%0d hart0_events=%0d hart1_events=%0d checks=%0d memory_events=%0d coherence_events=%0d bus_checks=%0d cache_checks=%0d writeback_checks=%0d atomics=%0d sc_successes=%0d sc_failures=%0d fp_epochs=%0d fp_events=%0d compressed_epochs=%0d compressed_events=%0d fault_epochs=%0d trap_events=%0d hartid_reads=%0d held_hart_checks=%0d final_byte_checks=%0d seed=%0d max_delay=%0d",epochs,hart_epochs[0],hart_epochs[1],case_mask[0],case_mask[1],rounding_mask[0],rounding_mask[1],fault_mask[0],fault_mask[1],events,hart_events[0],hart_events[1],checks,memory_events,coherence_events,bus_checks,cache_checks,writeback_checks,atomics,sc_successes,sc_failures,fp_epochs,fp_events,compressed_epochs,compressed_events,fault_epochs,trap_events,hartid_reads,held_hart_checks,final_byte_checks,seed,max_delay);
    $finish;
  end
endmodule
