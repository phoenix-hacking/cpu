`timescale 1ns/1ps
// Actual two-hart programs. A modeled uncached rendezvous device selects each
// legal program-order-preserving interleaving; it never supplies an expected
// value for an operation on the tested shared locations.
module cpu06_backlog4_litmus_tb;
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu06_pkg::*;
  import cpu06_ref_pkg::*;
  import cpu06_program_pkg::*;
  /* verilator lint_off BLKSEQ */
  localparam int LINES=64;
  localparam bit [63:0] X=BASE+64'h7300,Y=BASE+64'h7310;
  localparam bit [63:0] READY=BASE+64'h7380,DONE=BASE+64'h7390;
  localparam bit [63:0] GATE=64'h20001000;
  bit clk;initial begin clk=0;forever #5 clk=~clk;end
  logic rst_n=0;
  logic mem_req_valid,mem_req_ready,mem_rsp_valid,mem_rsp_ready;
  mem_req_t mem_req,pending_request;
  mem_rsp_t mem_rsp;
  retire_t retire[2]; csr_state_t state[2];
  coherence_event_t ev;
  cache_entry_t cache_state[2][LINES];
  logic [1:0] halted,msip,unused_done,unused_error;
  logic [63:0] l2_hits,l2_misses,l2_writebacks;
  logic unused_dma_ready,unused_dma_valid;
  mem_rsp_t unused_dma_rsp;
  rv64_memory physical,architecture,coherent_bytes;
  rv64_model model[2]; coherent_model ledger;
  typedef struct packed {bit valid;bit [63:0] address,value;bit sc;} ticket_t;
  ticket_t ticket[2];
  bit pending,active,ready_seen[2],done_seen[2];
  bit [63:0] pending_read,expected_memory[2],observed[2][2];
  int op_number[2];
  int litmus,ordering,warm_x,warm_y,interleaving,step;
  int unsigned max_delay=7,seed=1,cycles,events,checks,case_number;
  int unsigned fences,aq_ops,rl_ops,limit=0;
  int unsigned total_events,total_checks,total_cases;
  int unsigned delay_count;
  bit corrupt_result;

  cpu06_core #(.RESET_PC(BASE),.L1_LINES(LINES),.L2_LINES(128)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i('0),.time_i(64'(cycles)),
    .hart_reset_i(2'b00),.quiesce_i(2'b00),.quiesce_done_o(unused_done),
    .quiesce_error_o(unused_error),.dma_req_valid_i(1'b0),
    .dma_req_ready_o(unused_dma_ready),.dma_req_i('0),
    .dma_rsp_valid_o(unused_dma_valid),.dma_rsp_ready_i(1'b1),.dma_rsp_o(unused_dma_rsp),
    .mem_req_valid_o(mem_req_valid),.mem_req_ready_i(mem_req_ready),.mem_req_o(mem_req),
    .mem_rsp_valid_i(mem_rsp_valid),.mem_rsp_ready_o(mem_rsp_ready),.mem_rsp_i(mem_rsp),
    .retire_o(retire),.csr_state_o(state),.halted_o(halted),.msip_o(msip),
    .event_o(ev),.cache_o(cache_state),.l2_hits_o(l2_hits),.l2_misses_o(l2_misses),
    .l2_writebacks_o(l2_writebacks));

  task automatic require(input bit ok,input string diagnostic);
    checks++;if(!ok)$fatal(1,"%s",diagnostic);
  endtask
  function automatic int schedule_mask(input int index);
    case(index) 0:return 3;1:return 5;2:return 6;3:return 9;4:return 10;default:return 12;endcase
  endfunction
  function automatic bit writing(input int test,h,n);
    case(test)
      0:return h==0;
      1:return n==0;
      2:return n==1;
      default:return h==0;
    endcase
  endfunction
  function automatic int location(input int test,h,n);
    case(test)
      0:return h==0?n:1-n;
      1:return h==0?n:1-n;
      2:return h==0?1-n:n;
      default:return 0;
    endcase
  endfunction
  function automatic int written_value(input int test,h,n);
    return test==3&&h==0?n+1:1;
  endfunction
  function automatic bit warm_read(input int kind,h);
    return kind==3||(kind==1&&h==0)||(kind==2&&h==1);
  endfunction
  function automatic bit warm_write(input int kind,h);
    return (kind==4&&h==0)||(kind==5&&h==1);
  endfunction
  function automatic int wanted_state(input int kind,h);
    if(warm_write(kind,h))return int'(MSI_M);
    if(warm_read(kind,h))return int'(MSI_S);
    return int'(MSI_I);
  endfunction
  function automatic bit [63:0] gate_value(input int h);
    if(!active||step>=4)return 0;
    return ((schedule_mask(interleaving)>>step)&1)==h?64'(op_number[h]+1):0;
  endfunction
  function automatic bit [31:0] atomic_instruction(input bit store,input int addr_reg,result_reg,value);
    bit aq,rl;
    aq=ordering==2||ordering==4;rl=ordering==3||ordering==4;
    return (32'(store?1:0)<<27)|(32'(aq)<<26)|(32'(rl)<<25)|
      (32'(store?value:0)<<20)|(32'(addr_reg)<<15)|(3<<12)|
      (32'(result_reg)<<7)|32'h2f;
  endfunction
  task automatic image(input rv64_memory memory);
    bit [63:0] pc,poll_pc;
    memory.bytes.delete();memory.errors.delete();
    memory.write(X,0);memory.write(Y,0);memory.write(READY,0);memory.write(READY+8,0);
    memory.write(DONE,0);memory.write(DONE+8,0);
    pc=BASE;
    emit(memory,pc,csr('hf14,0,31,2));
    emit(memory,pc,(20<<7)|32'h17);emit(memory,pc,i_type(-4,20,0,20));
    emit(memory,pc,b_type(int'(BASE+64'h1000-pc),31,0,0));
    emit(memory,pc,ref_jump(int'(BASE+64'h2000-pc),0));
    for(int h=0;h<2;h++)begin
      pc=BASE+64'h1000+64'(h)*64'h1000;
      li(memory,pc,1,int'(GATE)+8*h);
      pointer(memory,pc,2,'h7380+8*h);
      pointer(memory,pc,3,'h7300);pointer(memory,pc,4,'h7310);
      for(int line_number=0;line_number<2;line_number++)begin
        int kind;kind=line_number==0?warm_x:warm_y;
        if(warm_read(kind,h))emit(memory,pc,i_type(0,3+line_number,3,0,7'h03));
        if(warm_write(kind,h))emit(memory,pc,s_type(0,0,3+line_number));
      end
      emit(memory,pc,i_type(1,0,0,5));emit(memory,pc,s_type(0,5,2));
      for(int n=0;n<2;n++)begin
        int addr_reg;addr_reg=3+location(litmus,h,n);
        emit(memory,pc,i_type(n+1,0,0,7));
        poll_pc=pc;
        emit(memory,pc,i_type(0,1,3,6,7'h03));
        emit(memory,pc,b_type(int'(poll_pc-pc),6,7,1));
        if(ordering==1)emit(memory,pc,32'h0330000f);
        if(writing(litmus,h,n))begin
          emit(memory,pc,i_type(written_value(litmus,h,n),0,0,8));
          if(ordering>=2)emit(memory,pc,atomic_instruction(1,addr_reg,0,8));
          else emit(memory,pc,s_type(0,8,addr_reg));
        end else begin
          if(ordering>=2)emit(memory,pc,atomic_instruction(0,addr_reg,10+n,0));
          else emit(memory,pc,i_type(0,addr_reg,3,10+n,7'h03));
        end
      end
      pointer(memory,pc,2,'h7390+8*h);
      emit(memory,pc,s_type(0,5,2));emit(memory,pc,32'h10500073);emit(memory,pc,ref_jump(-4,0));
      require(pc<BASE+64'h1300+64'(h)*64'h1000,"CPU06_B4_LITMUS_IMAGE_OVERLAP");
    end
  endtask

  always @(negedge clk)mem_req_ready=rst_n&&!pending&&!mem_rsp_valid&&
    (max_delay==0||cycles%7!=2);
  always @(posedge clk)begin
    if(!rst_n)begin cycles=0;pending=0;mem_rsp_valid<=0;mem_rsp<='0;end
    else begin
      cycles++;
      if(cycles>100000)$fatal(1,"CPU06_B4_LITMUS_WATCHDOG case=%0d step=%0d pc0=%h pc1=%h",case_number,step,model[0].pc,model[1].pc);
      if(mem_rsp_valid&&mem_rsp_ready)mem_rsp_valid<=0;
      if(mem_req_valid&&mem_req_ready)begin
        pending_request=mem_req;pending=1;delay_count=max_delay==0?0:(cycles*7+seed)%(max_delay+1);
        pending_read=physical.read(mem_req.addr&~64'd7);
        if(mem_req.addr>=GATE&&mem_req.addr<GATE+16)begin
          pending_read=gate_value(int'((mem_req.addr-GATE)>>3));
          coherent_bytes.write(mem_req.addr&~64'd7,pending_read);
          architecture.write(mem_req.addr&~64'd7,pending_read);
        end
      end else if(pending&&!mem_rsp_valid)begin
        if(delay_count!=0)delay_count--;
        else begin
          mem_rsp<='0;mem_rsp.id<=pending_request.id;mem_rsp.rdata<=pending_read;
          if(pending_request.kind==MEM_WRITE)
            physical.masked_write(pending_request.addr,pending_request.wdata,pending_request.wstrb);
          mem_rsp_valid<=1;pending=0;
        end
      end
      for(int h=0;h<2;h++)model[h].tick(64'(cycles),12'b0);
      #1;
      if(ev.valid)begin
        string problem;int h,n,loc;bit [63:0] prior,got;
        h=int'(ev.master);prior=coherent_bytes.read(ev.request.addr&~64'd7);
        if(active&&!ev.request.instruction&&ev.request.addr inside {X,Y})begin
          n=op_number[h];loc=location(litmus,h,n);
          require(step<4&&h==((schedule_mask(interleaving)>>step)&1)&&n<2,"CPU06_B4_LITMUS_ORDER");
          require(ev.request.addr==(loc==0?X:Y),"CPU06_B4_LITMUS_ADDRESS");
          require(ev.request.kind==(ordering>=2?MEM_AMO:(writing(litmus,h,n)?MEM_WRITE:MEM_READ)),"CPU06_B4_LITMUS_KIND");
          if(ordering>=2)begin
            require(ev.request.amo==5'(writing(litmus,h,n)?1:0),"CPU06_B4_LITMUS_ATOMIC_KIND");
          end
          if(writing(litmus,h,n))begin
            require(ev.request.wdata==64'(written_value(litmus,h,n)),"CPU06_B4_LITMUS_STORE_DATA");
            expected_memory[loc]=64'(written_value(litmus,h,n));
          end else begin
            got=ev.response.rdata;
            if(corrupt_result)got^=64'd1;
            require(got==expected_memory[loc],"CPU06_B4_LITMUS_RESULT");
            observed[h][n]=got;
          end
          op_number[h]++;step++;
        end
        problem=ledger.observe(ev);require(problem=="",{"CPU06_B4_COHERENCE ",problem});
        if(h<2&&!ev.request.instruction)begin
          require(!ticket[h].valid,"CPU06_B4_LITMUS_TICKET_REUSE");
          ticket[h]='{valid:1'b1,address:ev.request.addr,value:prior,sc:1'b0};
          if(ev.request.kind==MEM_WRITE&&ev.request.addr==READY+64'(h)*8)ready_seen[h]=1;
          if(ev.request.kind==MEM_WRITE&&ev.request.addr==DONE+64'(h)*8)done_seen[h]=1;
        end
        for(int line_number=0;line_number<LINES;line_number++)begin
          for(int hart=0;hart<2;hart++)begin
            problem=ledger.check_entry(cache_state[hart][line_number]);
            require(problem=="",{"CPU06_B4_CACHE ",problem});
          end
          problem=ledger.check_pair(cache_state[0][line_number],cache_state[1][line_number]);
          require(problem=="",{"CPU06_B4_PERMISSION ",problem});
        end
      end
      for(int h=0;h<2;h++)begin
        if(dut.reservation_clear[h])ledger.reserved[h]=0;
        if(retire[h].valid)begin
          string mismatch;
          require(!retire[h].trap,"CPU06_B4_LITMUS_UNEXPECTED_TRAP");
          if(retire[h].mem_valid)begin
            require(ticket[h].valid&&ticket[h].address==retire[h].mem_addr,"CPU06_B4_LITMUS_MEMORY_OWNER");
            model[h].bus_result_valid=1;model[h].bus_result=ticket[h].value;
            model[h].bus_sc_success=ticket[h].sc;ticket[h].valid=0;
          end
          mismatch=model[h].check(retire[h]);require(mismatch=="",{"CPU06_B4_ARCHITECTURE ",mismatch});
          events++;
          if(retire[h].insn==32'h0330000f)fences++;
          if(retire[h].insn[6:0]==7'h2f)begin
            if(retire[h].insn[26])aq_ops++;
            if(retire[h].insn[25])rl_ops++;
          end
        end
      end
    end
  end

  task automatic one_case;
    @(negedge clk);rst_n=0;active=0;step=0;checks=0;events=0;fences=0;aq_ops=0;rl_ops=0;
    for(int h=0;h<2;h++)begin ready_seen[h]=0;done_seen[h]=0;ticket[h]='0;op_number[h]=0;
      for(int n=0;n<2;n++)observed[h][n]=0;
    end
    expected_memory[0]=0;expected_memory[1]=0;
    physical=new();architecture=new();coherent_bytes=new();
    image(physical);image(architecture);image(coherent_bytes);ledger=new(coherent_bytes);
    for(int h=0;h<2;h++)begin model[h]=new(architecture);model[h].reset(BASE,64'(h));end
    repeat(4)@(negedge clk);rst_n=1;
    wait(ready_seen[0]&&ready_seen[1]);@(negedge clk);
    for(int line_number=0;line_number<2;line_number++)begin
      bit [63:0] addr;int index,kind;
      addr=line_number==0?X:Y;index=int'((addr>>4)&63);kind=line_number==0?warm_x:warm_y;
      for(int h=0;h<2;h++)begin
        int seen;seen=cache_state[h][index].base==addr?int'(cache_state[h][index].state):int'(MSI_I);
        require(seen==wanted_state(kind,h),$sformatf("CPU06_B4_INITIAL_CACHE line=%0d hart=%0d wanted=%0d seen=%0d",line_number,h,wanted_state(kind,h),seen));
      end
    end
    active=1;
    wait(halted==2'b11&&done_seen[0]&&done_seen[1]);@(negedge clk);
    require(step==4&&op_number[0]==2&&op_number[1]==2,"CPU06_B4_LITMUS_MISSING_OPERATION");
    require(coherent_bytes.read(X)==expected_memory[0]&&coherent_bytes.read(Y)==expected_memory[1],"CPU06_B4_LITMUS_FINAL_MEMORY");
    require(!ticket[0].valid&&!ticket[1].valid,"CPU06_B4_LITMUS_UNRETIRED_MEMORY");
    require(fences==(ordering==1?4:0),"CPU06_B4_LITMUS_FENCE_EXECUTION");
    require(aq_ops==((ordering==2||ordering==4)?4:0)&&rl_ops==((ordering==3||ordering==4)?4:0),"CPU06_B4_LITMUS_AQRL_EXECUTION");
    $display("CPU06_B4_LITMUS_CELL id=%0d litmus=%0d ordering=%0d cache_x=%0d cache_y=%0d schedule=%0d r00=%0d r01=%0d r10=%0d r11=%0d final_x=%0d final_y=%0d events=%0d checks=%0d",case_number,litmus,ordering,warm_x,warm_y,interleaving,observed[0][0],observed[0][1],observed[1][0],observed[1][1],expected_memory[0],expected_memory[1],events,checks);
    total_events+=events;total_checks+=checks;total_cases++;
  endtask
  initial begin
    void'($value$plusargs("MAX_DELAY=%d",max_delay));void'($value$plusargs("SEED=%d",seed));
    void'($value$plusargs("LIMIT=%d",limit));corrupt_result=$test$plusargs("CORRUPT_RESULT");
    case_number=0;total_events=0;total_checks=0;total_cases=0;
    for(litmus=0;litmus<4;litmus++)for(ordering=0;ordering<5;ordering++)
      for(warm_x=0;warm_x<6;warm_x++)for(warm_y=0;warm_y<6;warm_y++)
        for(interleaving=0;interleaving<6;interleaving++)begin
          one_case();case_number++;
          if(limit!=0&&case_number>=limit)begin
            $display("CPU06_B4_LITMUS_DEBUG cases=%0d",total_cases);$finish;
          end
        end
    require(total_cases==4320,"CPU06_B4_LITMUS_INCOMPLETE_DOMAIN");
    $display("CPU06_B4_LITMUS_PASS cases=%0d events=%0d checks=%0d seed=%0d delay=%0d",total_cases,total_events,total_checks,seed,max_delay);
    $finish;
  end
endmodule
