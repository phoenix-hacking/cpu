`timescale 1ns/1ps
module cpu06_backlog4_code_tb;
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu06_pkg::*;
  import cpu06_ref_pkg::*;
  import cpu06_program_pkg::*;
  /* verilator lint_off BLKSEQ */
  localparam int CACHE_LINES=64;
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
  logic unused_dma_req_ready,unused_dma_rsp_valid;
  mem_rsp_t unused_dma_rsp;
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
  int target_hart,scope_kind,global_kind,asid_variant,representation,fence_order;
  int unsigned cases_done,all_events,all_checks,limit=0;
  int unsigned old_code_retirements,new_code_retirements;
  bit remote_sfence,remote_ifence,pte_updated,code_updated,acknowledged,observed_old_copy;
  bit corrupt_code,corrupt_ack;
  function automatic int code_offset();return 'h300+(representation==2?14:0);endfunction
  function automatic int asid();return asid_variant==0?0:37;endfunction
  function automatic bit [31:0] remote_fence();
    return 32'h12000073|32'((scope_kind==1||scope_kind==3)?28:0)<<15|
      32'((scope_kind==2||scope_kind==3)?29:0)<<20;
  endfunction
  function automatic bit [15:0] cli(input int value);
    return 16'h4501|16'((value&31)<<2)|16'((value&32)<<7);
  endfunction
  int unsigned warm_resets,dirty_quiesces,peer_progress;
  cpu06_core #(.RESET_PC(BASE),.L1_LINES(CACHE_LINES),.L2_LINES(128)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i(irq),.time_i(time_value),.hart_reset_i(hart_reset),
    .quiesce_i(quiesce),.quiesce_done_o(quiesce_done),.quiesce_error_o(quiesce_error),
    .dma_req_valid_i(1'b0),.dma_req_ready_o(unused_dma_req_ready),.dma_req_i('0),
    .dma_rsp_valid_o(unused_dma_rsp_valid),.dma_rsp_ready_i(1'b1),.dma_rsp_o(unused_dma_rsp),
    .mem_req_valid_o(mem_req_valid),.mem_req_ready_i(mem_req_ready),.mem_req_o(mem_req),
    .mem_rsp_valid_i(mem_rsp_valid),.mem_rsp_ready_o(mem_rsp_ready),.mem_rsp_i(mem_rsp),
    .retire_o(retire),.csr_state_o(csr_state),.halted_o(halted),.msip_o(msip),
    .event_o(ev),.cache_o(cache_state),.l2_hits_o(l2_hits),.l2_misses_o(l2_misses),.l2_writebacks_o(l2_writebacks));
  assign time_value=64'(cycles);
  always @(negedge clk) mem_req_ready=rst_n&&!pending&&!mem_rsp_valid&&
    (max_delay==0||cycles%7!=2);
  task automatic require(input bit condition,input string why);
    checks++;if(!condition)$fatal(1,"CPU06_CORE_CHECK %s",why);
  endtask
  task automatic unused_original_image(input rv64_memory memory);
    load_image(memory,int'(iterations));
    // After an interrupt, repeat the real finish-marker store before WFI.
    // The handler's SFENCE makes the return fetch walk again; that walk can
    // evict its acknowledgment line. Storing after the return translation
    // leaves a genuine dirty owner at the supported quiesce boundary.
    memory.write(FINISH0+12,{32'b0,ref_jump(4,0)},4);
    memory.write(FINISH0+16,{32'b0,i_type(1,5,0,5)},4);
    memory.write(FINISH0+20,{32'b0,ref_jump(-16,0)},4);
    memory.write(FINISH1+12,{32'b0,ref_jump(4,0)},4);
    memory.write(FINISH1+16,{32'b0,i_type(1,5,0,5)},4);
    memory.write(FINISH1+20,{32'b0,ref_jump(-16,0)},4);
    // The surviving hart reads both finish markers through the real coherent
    // fabric before returning. Those retirements prove dirty data survived
    // quiescence and that ordinary peer execution continued during reset.
    memory.write(M_VECTOR+36,{32'b0,i_type(24,21,3,30,7'h03)},4);
    memory.write(M_VECTOR+40,{32'b0,i_type(32,21,3,31,7'h03)},4);
    memory.write(M_VECTOR+44,64'h30200073,4);
  endtask
  always @(posedge clk)begin
    if(!rst_n)begin cycles=0;pending=0;mem_rsp_valid<=0;mem_rsp<='0;end
    else begin
      cycles++;
      if(cycles>100000)$fatal(1,"CPU06_CORE_WATCHDOG events=%0d pc0=%h pc1=%h",events,reference_model[0].pc,reference_model[1].pc);
      if(mem_rsp_valid&&mem_rsp_ready)mem_rsp_valid<=0;
      if(mem_req_valid&&mem_req_ready)begin
        pending_request=mem_req;pending=1;
        delay_count=max_delay==0?0:(cycles*7+seed)%(max_delay+1);
        external_requests++;
      end else if(pending&&!mem_rsp_valid)begin
        if(delay_count!=0)delay_count--;
        else begin
          mem_rsp<='0;mem_rsp.id<=pending_request.id;
          mem_rsp.error<=pending_request.addr<BASE||pending_request.addr>=BASE+64'h10000;
          mem_rsp.rdata<=physical.read(pending_request.addr&~64'd7);
          if(pending_request.kind==MEM_WRITE&&pending_request.addr>=BASE&&pending_request.addr<BASE+64'h10000)
            physical.masked_write(pending_request.addr,pending_request.wdata,pending_request.wstrb);
          mem_rsp_valid<=1;pending=0;
        end
      end
      if(dut.req_valid[1-target_hart]&&dut.req_ready[1-target_hart]&&
         dut.request[1-target_hart].kind==MEM_WRITE&&
         dut.request[1-target_hart].addr==USER_CODE+64'(code_offset()))begin
        int index;index=int'(((USER_CODE+64'(code_offset()))>>4)&63);
        require(cache_state[target_hart][index].state!=MSI_I&&
                cache_state[target_hart][index].base==((USER_CODE+64'(code_offset()))&~64'd15),"CPU06_B4_OLD_PRIVATE_CODE_PRESENT");
        observed_old_copy=1;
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
        if(ev.request.kind==MEM_WRITE&&ev.request.addr==LEVEL0+8)begin
          require(h==1-target_hart,"CPU06_B4_PTE_WRITER");pte_updated=1;
        end
        if(ev.request.kind==MEM_WRITE&&ev.request.addr==USER_CODE+64'(code_offset()))begin
          require(h==1-target_hart&&pte_updated,"CPU06_B4_CODE_WRITER");code_updated=1;
        end
        if(ev.request.kind==MEM_WRITE&&ev.request.addr==RECORD+16)begin
          require(h==target_hart&&remote_sfence&&remote_ifence&&!corrupt_ack&&pte_updated&&code_updated,"CPU06_B4_ACK_ORDER");
          acknowledged=1;
        end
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
              interrupts++;require(h==target_hart&&retire[h].cause==64'h8000000000000003,"CPU06_B4_IPI_TARGET");
            end else begin
              user_ecalls++;require(retire[h].privilege==PRIV_U&&retire[h].cause==8,"expected delegated user ECALL");
            end
          end
          if((retire[h].insn&32'hfe007fff)==32'h12000073)begin
            sfences++;
            if(h==target_hart)begin
              require(retire[h].insn==remote_fence(),"CPU06_B4_SFENCE_SCOPE");remote_sfence=1;
            end
          end
          if(retire[h].insn==32'h0000100f)begin ifences++;if(h==target_hart)remote_ifence=1;end
          if(retire[h].pc==USER_VA+64'(code_offset())&&!retire[h].trap)begin
            bit [63:0] seen;seen=retire[h].rd_data;
            if(acknowledged)begin
              if(corrupt_code)seen^=1;
              require(seen==9,"CPU06_B4_CODE_VERSION");new_code_retirements++;
            end else begin
              require(h==target_hart&&seen==7,"CPU06_B4_OLD_CODE_VERSION");old_code_retirements++;
            end
          end
        end
        if(ev.valid)for(int n=0;n<CACHE_LINES;n++)begin
          string problem;
          problem=ledger.check_entry(cache_state[h][n]);require(problem=="",problem);
          problem=ledger.check_pair(cache_state[h][n],cache_state[1-h][n]);require(problem=="",problem);
        end
      end
      if(!finished&&halted==2'b11&&coherent_bytes.read(RECORD+24)==1&&coherent_bytes.read(RECORD+32)==1)finished=1;
    end
  end

  task automatic launch_variant(input rv64_memory memory,ref bit [63:0] pc,input bit [63:0] resume_pc);
    pointer(memory,pc,25,int'(resume_pc-BASE));
    li(memory,pc,24,int'(USER_VA)+code_offset());emit(memory,pc,csr('h141,24,0));
    emit(memory,pc,i_type(256,0,0,5));emit(memory,pc,csr('h100,5,0,3));
    emit(memory,pc,32'h10200073);
  endtask
  task automatic variant_image(input rv64_memory memory);
    bit [63:0] pc,loop_pc,satp_pc;bit found;
    load_image(memory,int'(iterations));
    // Every form is executed by the production decoder. The implementation
    // legally over-fences nonzero page/ASID operands by clearing both TLBs.
    if(global_kind==1)memory.write(LEVEL0+8,((OLD_DATA>>12)<<10)|64'hf7);
    if(global_kind==2)memory.write(LEVEL1,((LEVEL0>>12)<<10)|64'h21);
    found=0;satp_pc=0;
    for(int offset=0;offset<'h200;offset+=4)
      if(memory.read(BASE+64'(offset),4)==64'(csr('h180,5,0)))begin satp_pc=BASE+64'(offset);found=1;end
    require(found,"CPU06_B4_SATP_INSTRUCTION_ANCHOR");
    pc=satp_pc;li(memory,pc,7,asid());emit(memory,pc,i_type(44,7,1,7));
    emit(memory,pc,(7<<20)|(5<<15)|(6<<12)|(5<<7)|32'h33);
    emit(memory,pc,csr('h180,5,0));pointer(memory,pc,5,'h200);
    emit(memory,pc,csr('h341,5,0));emit(memory,pc,32'h30200073);
    require(pc<S_COMMON,"CPU06_B4_BOOT_IMAGE_OVERLAP");
    memory.write(S_COMMON+20,64'(b_type(int'(HART1-(S_COMMON+20)),11,0,target_hart==1?1:0)),4);
    pc=HART0;loop_pc=pc;
    emit(memory,pc,i_type(8,21,3,5,7'h03));emit(memory,pc,b_type(int'(loop_pc-pc),5,0,0));
    pointer(memory,pc,24,'h6008);
    li(memory,pc,5,int'(((NEW_DATA>>12)<<10)|(global_kind==1?64'hf7:64'hd7)));
    emit(memory,pc,s_type(0,5,24));
    pointer(memory,pc,24,'h8000+code_offset());
    if(representation==1)begin
      li(memory,pc,5,int'(cli(9)));emit(memory,pc,s_type(0,5,24,1));
    end else if(representation==2)begin
      li(memory,pc,5,int'(i_type(9,0,0,10)&32'hffff));emit(memory,pc,s_type(0,5,24,1));
      li(memory,pc,5,int'(i_type(9,0,0,10)>>16));emit(memory,pc,s_type(2,5,24,1));
    end else begin
      li(memory,pc,5,int'(i_type(9,0,0,10)));emit(memory,pc,s_type(0,5,24,2));
    end
    emit(memory,pc,32'h0330000f);
    if(fence_order!=1)begin emit(memory,pc,32'h12000073);emit(memory,pc,32'h0000100f);end
    if(fence_order==2)repeat(8)emit(memory,pc,32'h00000013);
    li(memory,pc,24,'h02000000);emit(memory,pc,i_type(1,0,0,5));
    emit(memory,pc,s_type(4*target_hart,5,24,2));
    loop_pc=pc;emit(memory,pc,i_type(16,21,3,5,7'h03));emit(memory,pc,b_type(int'(loop_pc-pc),5,0,0));
    if(fence_order==1)begin emit(memory,pc,32'h12000073);emit(memory,pc,32'h0000100f);end
    launch_variant(memory,pc,FINISH0);require(pc<HART1,"CPU06_B4_WRITER_IMAGE_OVERLAP");
    pc=HART1;launch_variant(memory,pc,HART1_AFTER);
    pc=HART1_AFTER;emit(memory,pc,i_type(1,0,0,5));emit(memory,pc,s_type(8,5,21));
    loop_pc=pc;emit(memory,pc,i_type(16,21,3,5,7'h03));emit(memory,pc,b_type(int'(loop_pc-pc),5,0,0));
    launch_variant(memory,pc,FINISH1);
    pc=M_VECTOR;
    li(memory,pc,28,'h02000000);emit(memory,pc,i_type(2,11,1,29));
    emit(memory,pc,r_type(29,28,28));emit(memory,pc,s_type(0,0,28,2));
    li(memory,pc,28,int'(DATA_VA));li(memory,pc,29,asid());
    emit(memory,pc,remote_fence());emit(memory,pc,32'h0000100f);
    emit(memory,pc,i_type(1,0,0,28));emit(memory,pc,s_type(16,28,21));emit(memory,pc,32'h30200073);
    pc=USER_CODE+64'(code_offset());
    if(representation==1)begin memory.write(pc,64'(cli(7)),2);pc+=2;end
    else emit(memory,pc,i_type(7,0,0,10));
    li(memory,pc,13,int'(DATA_VA));emit(memory,pc,i_type(0,13,3,12,7'h03));
    emit(memory,pc,i_type(4,11,1,14));emit(memory,pc,r_type(14,13,13));
    emit(memory,pc,s_type(256,10,13));emit(memory,pc,s_type(264,12,13));emit(memory,pc,32'h00000073);
  endtask
  task automatic one_case;
    @(negedge clk);rst_n=0;
    irq=0;hart_reset=0;quiesce=0;checks=0;events=0;memory_events=0;interrupts=0;user_ecalls=0;
    sfences=0;ifences=0;ptw_requests=0;external_requests=0;have_memory_retirement=0;last_memory_retirement=0;finished=0;
    remote_sfence=0;remote_ifence=0;pte_updated=0;code_updated=0;acknowledged=0;observed_old_copy=0;
    old_code_retirements=0;new_code_retirements=0;
    physical=new();architecture=new();coherent_bytes=new();
    variant_image(physical);variant_image(architecture);variant_image(coherent_bytes);ledger=new(coherent_bytes);
    for(int h=0;h<2;h++)begin reference_model[h]=new(architecture);reference_model[h].reset(BASE,64'(h));hart_events[h]=0;modes[h]=0;ticket[h]='0;end
    repeat(4)@(negedge clk);rst_n=1;
    wait(finished);@(negedge clk);
    require(coherent_bytes.read(RECORD)==64'(2*iterations),"CPU06_B4_SHARED_ATOMIC_COUNT");
    require(coherent_bytes.read(OLD_DATA+64'h100+64'(target_hart)*16)==7&&
            coherent_bytes.read(OLD_DATA+64'h108+64'(target_hart)*16)==11,"CPU06_B4_OLD_SIGNATURE");
    for(int h=0;h<2;h++)begin
      require(coherent_bytes.read(NEW_DATA+64'h100+64'(h)*16)==9&&
              coherent_bytes.read(NEW_DATA+64'h108+64'(h)*16)==99,"CPU06_B4_NEW_SIGNATURE");
      require(modes[h]==4'b1011&&csr_state[h].satp[59:44]==16'(asid()),"CPU06_B4_PRIVILEGE_ASID");
    end
    require(interrupts==1&&user_ecalls==3&&remote_sfence&&remote_ifence&&acknowledged,"CPU06_B4_SYNCHRONIZATION_MILESTONES");
    require(old_code_retirements==1&&new_code_retirements==2&&observed_old_copy,"CPU06_B4_CODE_VERSIONS_EXECUTED");
    require(!ticket[0].valid&&!ticket[1].valid,"CPU06_B4_DRAINED_RETIREMENT");
    require(old_word_seen&&old_decode_seen&&new_decode_seen==3&&remote_word_flush&&ipi_word_flush,"CPU06_B4_CODE_COMPLETE_WITNESS");
    require(old_first_seen==(representation==2)&&old_second_seen==(representation==2),"CPU06_B4_CODE_HALF_WITNESS");
    $display("CPU06_B4_CODE_CELL id=%0d target=%0d scope=%0d global=%0d asid=%0d representation=%0d fence_order=%0d events=%0d checks=%0d old=1 new=2 ipi=1 word=1 olddecode=1 newdecode=3 split=%0d fenceclear=1 ipiclear=1",cases_done,target_hart,scope_kind,global_kind,asid(),representation,fence_order,events,checks,representation==2);
    cases_done++;all_events+=events;all_checks+=checks;
  endtask
  initial begin
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));
    void'($value$plusargs("LIMIT=%d",limit));iterations=4;
    corrupt_code=$test$plusargs("CORRUPT_CODE");corrupt_ack=$test$plusargs("CORRUPT_ACK");
    cases_done=0;all_events=0;all_checks=0;
    for(target_hart=0;target_hart<2;target_hart++)for(scope_kind=0;scope_kind<1;scope_kind++)
      for(global_kind=0;global_kind<1;global_kind++)for(asid_variant=0;asid_variant<1;asid_variant++)
        for(representation=0;representation<3;representation++)for(fence_order=0;fence_order<3;fence_order++)begin
          one_case();
          if(limit!=0&&cases_done>=limit)begin $display("CPU06_B4_CODE_DEBUG cases=%0d",cases_done);$finish;end
        end
    require(cases_done==18,"CPU06_B4_CODE_INCOMPLETE_DOMAIN");
    $display("CPU06_B4_CODE_PASS cases=%0d events=%0d checks=%0d seed=%0d delay=%0d",cases_done,all_events,all_checks,seed,max_delay);$finish;
  end
  // Observe the implemented frontend representations, not just cache contents.
  logic [1:0] observed_word_valid,observed_spec_valid,observed_prediction;
  logic [1:0] observed_interrupt;
  logic [3:0] observed_engine_state[2];logic [1:0] observed_access_kind[2];
  logic [63:0] observed_pc[2],observed_word_va[2],observed_word_data[2];
  logic [31:0] observed_raw[2],observed_decoded[2];logic [2:0] observed_length[2];
  logic [15:0] observed_second_half[2];
  bit old_word_seen,old_decode_seen,old_first_seen,old_second_seen,remote_word_flush,ipi_word_flush;
  bit [1:0] new_decode_seen;
  bit corrupt_word_flush,corrupt_decode;
  for(genvar h=0;h<2;h++)begin: representation_observer
    assign observed_word_valid[h]=dut.harts[h].cpu.engine.word_valid;
    assign observed_spec_valid[h]=dut.harts[h].cpu.engine.spec_valid;
    assign observed_prediction[h]=dut.harts[h].cpu.engine.pred_inflight;
    assign observed_interrupt[h]=dut.harts[h].cpu.engine.trap_interrupt_q;
    assign observed_engine_state[h]=4'(dut.harts[h].cpu.engine.state);
    assign observed_access_kind[h]=2'(dut.harts[h].cpu.engine.access_kind);
    assign observed_pc[h]=dut.harts[h].cpu.engine.pc;
    assign observed_word_va[h]=dut.harts[h].cpu.engine.word_va;
    assign observed_word_data[h]=dut.harts[h].cpu.engine.word_data;
    assign observed_raw[h]=dut.harts[h].cpu.engine.raw0_q;
    assign observed_decoded[h]=dut.harts[h].cpu.engine.decoded0;
    assign observed_length[h]=dut.harts[h].cpu.engine.len0;
    assign observed_second_half[h]=dut.harts[h].cpu.engine.shifted_word;
  end
  initial begin
    corrupt_word_flush=$test$plusargs("CORRUPT_WORD_FLUSH");
    corrupt_decode=$test$plusargs("CORRUPT_DECODE");
  end
  always @(posedge clk)begin
    bit [1:0] check_flush,check_ipi;
    check_flush=0;check_ipi=0;
    if(!rst_n)begin
      old_word_seen=0;old_decode_seen=0;old_first_seen=0;old_second_seen=0;
      remote_word_flush=0;ipi_word_flush=0;new_decode_seen=0;
    end else begin
      for(int h=0;h<2;h++)begin
        bit [63:0] shifted;bit [31:0] expected,actual;
        require(!observed_spec_valid[h]&&!observed_prediction[h],"CPU06_B4_CODE_NO_PREDICTIVE_STATE");
        if(h==target_hart&&!acknowledged&&observed_word_valid[h]&&
           observed_word_va[h]==((USER_VA+64'(code_offset()))&~64'd7))begin
          shifted=observed_word_data[h]>>(8*(code_offset()%8));
          expected=representation==1?{16'b0,cli(7)}:i_type(7,0,0,10);
          require(shifted[15:0]==expected[15:0],"CPU06_B4_CODE_OLD_WORD_BYTES");
          if(representation==0)require(shifted[31:0]==expected,"CPU06_B4_CODE_OLD_WORD_BYTES");
          old_word_seen=1;
        end
        if(observed_pc[h]==USER_VA+64'(code_offset()))begin
          if(h==target_hart&&!acknowledged&&representation==2&&
             observed_access_kind[h]==1&&observed_engine_state[h]==1)begin
            expected=i_type(7,0,0,10);
            require(observed_raw[h][15:0]==expected[15:0]&&observed_word_valid[h],"CPU06_B4_CODE_FIRST_HALF");
            old_first_seen=1;
          end
          if(h==target_hart&&!acknowledged&&representation==2&&
             observed_access_kind[h]==1&&observed_engine_state[h]==4&&dut.rsp_valid[h]&&dut.rsp_ready[h])begin
            expected=i_type(7,0,0,10);
            require(observed_second_half[h]==expected[31:16],"CPU06_B4_CODE_SECOND_HALF");old_second_seen=1;
          end
          if(observed_engine_state[h]==5)begin
            expected=i_type(acknowledged?9:7,0,0,10);actual=observed_decoded[h];
            if(acknowledged&&corrupt_decode)actual^=32'h200000;
            require(actual==expected,acknowledged?"CPU06_B4_CODE_NEW_DECODE":"CPU06_B4_CODE_OLD_DECODE");
            require(observed_raw[h]==(representation==1?{16'b0,cli(acknowledged?9:7)}:expected)&&
                    observed_length[h]==3'(representation==1?2:4),"CPU06_B4_CODE_RAW_LENGTH");
            require(observed_word_valid[h]==(representation!=2),"CPU06_B4_CODE_SPLIT_WORD_INVALIDATED");
            if(acknowledged)new_decode_seen[h]=1;
            else begin require(h==target_hart,"CPU06_B4_CODE_OLD_DECODE_HART");old_decode_seen=1;end
          end
        end
        if(h==target_hart&&observed_engine_state[h]==7&&observed_decoded[h]==32'h0000100f)begin
          require(observed_word_valid[h],"CPU06_B4_CODE_LIVE_WORD_BEFORE_FENCE");check_flush[h]=1;
        end
        if(h==target_hart&&observed_engine_state[h]==8&&observed_interrupt[h])check_ipi[h]=1;
      end
      #2;
      for(int h=0;h<2;h++)begin
        if(check_flush[h])begin
          bit seen;seen=observed_word_valid[h];if(corrupt_word_flush)seen=1;
          require(!seen&&!observed_spec_valid[h],"CPU06_B4_CODE_WORD_FLUSH");remote_word_flush=1;
        end
        if(check_ipi[h])begin
          require(!observed_word_valid[h]&&!observed_spec_valid[h],"CPU06_B4_CODE_IPI_WORD_FLUSH");ipi_word_flush=1;
        end
      end
    end
  end

endmodule
