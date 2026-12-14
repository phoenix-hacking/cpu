`timescale 1ns/1ps
module cpu06_backlog4_stress_tb;
  // The active BFM and passive ledger use ordered blocking updates; this is
  // verification code, not clocked RTL storage.
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu06_pkg::*;
  localparam int L1_LINES=4,L2_LINES=8;
  localparam logic [63:0] RAM=64'h8000_0000;
  bit clk;
  initial begin clk=0; forever #5 clk=~clk; end
  logic rst_n=0;
  logic [1:0] req_valid,req_ready,rsp_valid,rsp_ready,reservation_clear;
  mem_req_t req[2]; mem_rsp_t rsp[2];
  logic [1:0] quiesce,quiesce_done,quiesce_error,snoop_pause,manual_pause,msip;
  logic dma_req_valid,dma_req_ready,dma_rsp_valid,dma_rsp_ready;
  mem_req_t dma_req; mem_rsp_t dma_rsp;
  logic mem_req_valid,mem_req_ready,mem_rsp_valid,mem_rsp_ready;
  mem_req_t mem_req; mem_rsp_t mem_rsp;
  coherence_event_t ev;
  cache_entry_t cache_state[2][L1_LINES];
  logic [63:0] l2_hits,l2_misses,l2_writebacks;
  byte unsigned physical[longint unsigned],architectural[longint unsigned];
  bit pending[3]; mem_req_t accepted[3];
  bit reservation_valid[2]; logic [63:0] reservation_addr[2];
  logic [2:0] reservation_size[2];
  logic [15:0] next_id[3];
  int unsigned cycles,checks,transactions,reads,writes,lr_count,sc_pass,sc_fail;
  int unsigned interventions,invalidations,errors,mem_transactions,litmus_checks;
  bit lrsc_cross_seen[2][3][10];
  int unsigned lrsc_cross_cells=0,lrsc_retry_successes=0;
  int unsigned seed=1,max_delay=7;
  logic [8:0] amo32_seen,amo64_seen;
  longint unsigned expected_serial;
  bit memory_pending,injection_armed,fail_write;
  logic [63:0] fail_address;
  mem_req_t memory_request;
  bit memory_error;
  int unsigned memory_delay;
  bit mutate_data,mutate_permission;
  bit mutation_used;
  bit hold_read_request,hold_write_request,hold_read_response,hold_write_response;
  bit corrupt_grant,corrupt_stability,corrupt_owner;
  int accepted_count,cells;
  mem_req_t stalled_request;mem_rsp_t stalled_response;

  cpu06_fabric #(.L1_LINES(L1_LINES),.L2_LINES(L2_LINES)) dut(
    .clk_i(clk),.rst_ni(rst_n),.req_valid_i(req_valid),.req_ready_o(req_ready),.req_i(req),
    .rsp_valid_o(rsp_valid),.rsp_ready_i(rsp_ready),.rsp_o(rsp),
    .reservation_clear_i(reservation_clear),.quiesce_i(quiesce),
    .quiesce_done_o(quiesce_done),.quiesce_error_o(quiesce_error),.snoop_pause_i(snoop_pause),
    .dma_req_valid_i(dma_req_valid),.dma_req_ready_o(dma_req_ready),.dma_req_i(dma_req),
    .dma_rsp_valid_o(dma_rsp_valid),.dma_rsp_ready_i(dma_rsp_ready),.dma_rsp_o(dma_rsp),
    .msip_o(msip),.mem_req_valid_o(mem_req_valid),.mem_req_ready_i(mem_req_ready),
    .mem_req_o(mem_req),.mem_rsp_valid_i(mem_rsp_valid),.mem_rsp_ready_o(mem_rsp_ready),
    .mem_rsp_i(mem_rsp),.event_o(ev),.cache_o(cache_state),
    .l2_hits_o(l2_hits),.l2_misses_o(l2_misses),.l2_writebacks_o(l2_writebacks));

  function automatic byte unsigned initial_byte(input logic [63:0] a);
    return 8'(a^(a>>8)^64'h5a);
  endfunction
  function automatic logic [63:0] physical_word(input logic [63:0] a);
    logic [63:0] v; longint unsigned base;
    base=a&~64'd7; v=0;
    for(int b=0;b<8;b++) v[b*8+:8]=(physical.exists(base+64'(b))!=0)?
      physical[base+64'(b)]:initial_byte(base+64'(b));
    return v;
  endfunction
  function automatic logic [63:0] model_word(input logic [63:0] a);
    logic [63:0] v; longint unsigned base;
    base=a&~64'd7; v=0;
    for(int b=0;b<8;b++) v[b*8+:8]=(architectural.exists(base+64'(b))!=0)?
      architectural[base+64'(b)]:initial_byte(base+64'(b));
    return v;
  endfunction
  function automatic int amo_index(input logic [4:0] operation);
    case(operation)
      0:return 0; 1:return 1; 4:return 2; 8:return 3; 12:return 4;
      16:return 5; 20:return 6; 24:return 7; 28:return 8;
      default:return -1;
    endcase
  endfunction
  // Independent arithmetic oracle: its 32-bit path performs 32-bit comparisons
  // directly, rather than reusing the DUT's sign-extended common datapath.
  function automatic logic [63:0] amo_reference(input mem_req_t r,input logic [63:0] prior);
    logic [31:0] a32,b32,c32;
    logic [63:0] a64,b64,c64,result;
    a32=r.addr[2]?prior[63:32]:prior[31:0];
    b32=r.addr[2]?r.wdata[63:32]:r.wdata[31:0];
    a64=prior; b64=r.wdata; c32=0; c64=0;
    case(r.amo)
      0: begin c32=a32+b32; c64=a64+b64; end
      1: begin c32=b32; c64=b64; end
      4: begin c32=a32^b32; c64=a64^b64; end
      8: begin c32=a32|b32; c64=a64|b64; end
      12:begin c32=a32&b32; c64=a64&b64; end
      16:begin c32=$signed(a32)<$signed(b32)?a32:b32; c64=$signed(a64)<$signed(b64)?a64:b64; end
      20:begin c32=$signed(a32)>$signed(b32)?a32:b32; c64=$signed(a64)>$signed(b64)?a64:b64; end
      24:begin c32=a32<b32?a32:b32; c64=a64<b64?a64:b64; end
      28:begin c32=a32>b32?a32:b32; c64=a64>b64?a64:b64; end
      default:$fatal(1,"CPU06_REFERENCE_UNKNOWN_AMO");
    endcase
    result=c64;
    if(r.size==2) begin
      result=prior;
      if(r.addr[2]) result[63:32]=c32; else result[31:0]=c32;
    end
    return result;
  endfunction
  task automatic require(input bit condition,input string reason);
    checks++;
    if(!condition) $fatal(1,"CPU06_B4_STRESS_ORACLE %s",reason);
  endtask

  always @(negedge clk) mem_req_ready=rst_n&&!memory_pending&&!mem_rsp_valid&&
    (max_delay==0||cycles%7!=2)&&
    !(hold_read_request&&mem_req.kind==MEM_READ)&&!(hold_write_request&&mem_req.kind==MEM_WRITE);
  always @(posedge clk) begin
    if(!rst_n) begin
      cycles=0; memory_pending=0; mem_rsp_valid<=0; mem_rsp<='0;
      memory_request='0; memory_delay=0; memory_error=0;
      for(int h=0;h<3;h++) pending[h]=0;
    end else begin
      cycles++;
      if(cycles>500000) $fatal(1,"CPU06_WATCHDOG");
      for(int h=0;h<2;h++) begin
        if(reservation_clear[h]||quiesce_done[h]) reservation_valid[h]=0;
        if(req_valid[h]&&req_ready[h]) begin
          require(!pending[h],"one outstanding request per hart");
          pending[h]=1; accepted[h]=req[h];accepted_count++;
        end
        if(rsp_valid[h]&&rsp_ready[h]) begin
          require(pending[h]&&rsp[h].id==accepted[h].id,"response owner and ID");
          pending[h]=0;
        end
      end
      if(dma_req_valid&&dma_req_ready) begin
        require(!pending[2],"one DMA request outstanding"); pending[2]=1; accepted[2]=dma_req;accepted_count++;
      end
      if(dma_rsp_valid&&dma_rsp_ready) begin
        require(pending[2]&&dma_rsp.id==accepted[2].id,"DMA response identity"); pending[2]=0;
      end
      require(int'(pending[0])+int'(pending[1])+int'(pending[2])<=1,"CPU06_B4_STRESS_OWNER one globally accepted transaction");
      require($countones({dma_req_valid&&dma_req_ready,req_valid&req_ready})<=1,"CPU06_B4_STRESS_GRANT one grant per cycle");
      if(mem_rsp_valid&&mem_rsp_ready) mem_rsp_valid<=0;
      if(mem_req_valid&&mem_req_ready) begin
        memory_request=mem_req; memory_pending=1;
        memory_delay=max_delay==0?0:(cycles*7+seed)% (max_delay+1);
        memory_error=injection_armed&&mem_req.addr==fail_address&&
          (mem_req.kind==MEM_WRITE)==fail_write;
        if(memory_error) injection_armed=0;
        mem_transactions++;
      end else if(memory_pending&&!mem_rsp_valid&&
          !(hold_write_response&&memory_request.kind==MEM_WRITE)&&!(hold_read_response&&memory_request.kind==MEM_READ)) begin
        if(memory_delay!=0) memory_delay--;
        else begin
          mem_rsp<='0; mem_rsp.id<=memory_request.id;
          mem_rsp.error<=memory_error;
          mem_rsp.rdata<=physical_word(memory_request.addr);
          if(memory_request.kind==MEM_WRITE&&!memory_error)
            for(int b=0;b<8;b++) if(memory_request.wstrb[b])
              physical[(memory_request.addr&~64'd7)+64'(b)]=memory_request.wdata[b*8+:8];
          mem_rsp_valid<=1; memory_pending=0;
        end
      end
    end
  end
  always @(negedge clk) begin
    if(!rst_n) snoop_pause=0;
    else begin
      snoop_pause=manual_pause;
      if(max_delay!=0) begin
        snoop_pause[0]|=(cycles%13<3);
        snoop_pause[1]|=(cycles%17<4);
      end
      if(ev.valid) begin
        mem_req_t r;
        logic [63:0] expected,updated,observed;
        bit successful_sc,write_happened,is_ram;
        int master;
        master=int'(ev.master); r=ev.request;
        require(master<3&&pending[master]&&r==accepted[master],"event request identity");
        require(ev.serial==expected_serial,"unique increasing serialization ID");
        expected_serial++; transactions++;
        if(ev.dirty_intervention) interventions++;
        if(ev.invalidated) invalidations++;
        is_ram=r.addr[63:31]==33'd1 || (r.addr>=DMA_BASE&&r.addr<DMA_LIMIT);
        if(ev.response.error) begin
          errors++; if(master<2) reservation_valid[master]=0;
        end else if(is_ram) begin
          expected=model_word(r.addr); updated=expected;
          successful_sc=0;
          if(master<2) successful_sc=reservation_valid[master]&&
            reservation_addr[master]==r.addr&&reservation_size[master]==r.size;
          write_happened=r.kind inside {MEM_WRITE,MEM_AMO} || (r.kind==MEM_SC&&successful_sc);
          observed=ev.response.rdata;
          if(mutate_data&&!mutation_used&&ev.dirty_intervention) begin observed^=1; mutation_used=1; end
          if(r.kind inside {MEM_READ,MEM_LR,MEM_AMO})
            require(observed==expected,"CPU06_DIRTY_VALUE authoritative data");
          if(r.kind==MEM_SC) begin
            require(ev.response.sc_success==successful_sc,"SC success exactly matches reservation");
            if(successful_sc) sc_pass++; else sc_fail++;
            reservation_valid[master]=0;
          end
          if(write_happened) begin
            if(r.kind==MEM_AMO) begin
              updated=amo_reference(r,expected);
              if(r.size==2) amo32_seen[amo_index(r.amo)]=1;
              else amo64_seen[amo_index(r.amo)]=1;
            end else for(int b=0;b<8;b++) if(r.wstrb[b]) updated[b*8+:8]=r.wdata[b*8+:8];
            for(int b=0;b<8;b++) architectural[(r.addr&~64'd7)+64'(b)]=updated[b*8+:8];
            for(int h=0;h<2;h++) if(reservation_addr[h][63:4]==r.addr[63:4]) reservation_valid[h]=0;
            writes++;
          end else reads++;
          if(r.kind==MEM_LR) begin
            reservation_valid[master]=1; reservation_addr[master]=r.addr;
            reservation_size[master]=r.size; lr_count++;
          end
        end
      end
      // Permissions and byte values are checked independently of the DUT's
      // cache transition assertions, at every visible state boundary.
      for(int h=0;h<2;h++) for(int n=0;n<L1_LINES;n++) begin
        cache_entry_t e;
        e=cache_state[h][n];
        if(mutate_permission&&!mutation_used&&ev.valid&&ev.invalidated&&
            h==1-int'(ev.master)&&n==int'(ev.request.addr[5:4])) begin
          // Inject a stale shared copy into the observation stream after a
          // writer was granted M. The ordinary permission checker must reject.
          e=cache_state[ev.master[0]][n]; e.state=MSI_S; mutation_used=1;
        end
        if(e.state!=MSI_I) begin
          require(e.data[63:0]==model_word(e.base)&&e.data[127:64]==model_word(e.base+8),
                  "all valid private bytes equal latest architectural values");
          for(int m=0;m<L1_LINES;m++) if(cache_state[1-h][m].state!=MSI_I&&
              cache_state[1-h][m].base==e.base)
            require(e.state==MSI_S&&cache_state[1-h][m].state==MSI_S,"CPU06_PERMISSION single writer");
        end
      end
    end
  end

  task automatic access(input int master,input mem_kind_t kind,input logic [63:0] address,
      input logic [63:0] value,input int size,input logic [4:0] amo,
      output mem_rsp_t result);
    mem_req_t r; int watchdog;
    r='0; r.addr=address; r.kind=kind; r.size=3'(size); r.amo=amo;
    r.wdata=value<<(address[2:0]*8);
    r.wstrb=(kind inside {MEM_WRITE,MEM_SC,MEM_AMO})?
      8'(((64'd1<<(1<<size))-1)<<address[2:0]):8'h00;
    r.id=next_id[master]; next_id[master]++;
    @(negedge clk);
    if(master==2) begin dma_req=r; dma_req_valid=1; end
    else begin req[master]=r; req_valid[master]=1; end
    watchdog=0;
    do begin @(posedge clk); watchdog++; if(watchdog>20000)$fatal(1,"CPU06_GRANT_TIMEOUT"); end
      while(master==2?!dma_req_ready:!req_ready[master]);
    @(negedge clk);
    if(master==2) dma_req_valid=0; else req_valid[master]=0;
    watchdog=0;
    do begin @(posedge clk); watchdog++; if(watchdog>20000)$fatal(1,"CPU06_RESPONSE_TIMEOUT"); end
      while(master==2?!dma_rsp_valid:!rsp_valid[master]);
    repeat(1+(int'(r.id)%4)) @(posedge clk);
    @(negedge clk);
    if(master==2) dma_rsp_ready=1; else rsp_ready[master]=1;
    @(posedge clk); result=master==2?dma_rsp:rsp[master];
    @(negedge clk);
    if(master==2) dma_rsp_ready=0; else rsp_ready[master]=0;
  endtask
  task automatic read_check(input int h,input logic [63:0] address,input logic [63:0] expected);
    mem_rsp_t result; access(h,MEM_READ,address,0,3,0,result);
    require(!result.error&&result.rdata==expected,"directed read value");
  endtask
  task automatic put(input int h,input logic [63:0] address,input logic [63:0] value);
    mem_rsp_t result; access(h,MEM_WRITE,address,value,3,0,result);
    require(!result.error,"directed write succeeds");
  endtask
  task automatic worker(input int h,input int count,input logic [63:0] address);
    mem_rsp_t result;
    for(int n=0;n<count;n++) begin
      access(h,MEM_AMO,address,1,3,0,result);
      require(!result.error,"concurrent atomic add succeeds");
    end
  endtask
  function automatic int winner(input int mask,turn);
    for(int step=0;step<3;step++)if((mask&(1<<((turn+step)%3)))!=0)return (turn+step)%3;
    return -1;
  endfunction
  function automatic mem_req_t candidate(input int master,sharing);
    mem_req_t r;
    r='0;r.size=3;r.id=next_id[master]++;
    if(master==2)begin r.addr=DMA_BASE;r.kind=MEM_READ;end
    else begin
      r.addr=RAM+64'h4000+(sharing==0?64'(master)*256:sharing==1?64'(master)*8:0);
      r.kind=sharing==2?MEM_AMO:(sharing==3&&master==1?MEM_READ:MEM_WRITE);
      r.wstrb=r.kind==MEM_READ?8'h00:8'hff;r.wdata=sharing==2?1:64'(master+81);r.amo=0;
    end
    return r;
  endfunction
  task automatic reset_case;
    @(negedge clk);rst_n=0;req_valid=0;dma_req_valid=0;rsp_ready=0;dma_rsp_ready=0;
    manual_pause=0;quiesce=0;reservation_clear=0;hold_read_request=0;hold_write_request=0;
    hold_read_response=0;hold_write_response=0;expected_serial=0;physical.delete();architectural.delete();
    for(int h=0;h<2;h++)begin reservation_valid[h]=0;reservation_addr[h]=0;reservation_size[h]=0;end
    for(int h=0;h<3;h++)next_id[h]=16'hfff0;
    repeat(3)@(negedge clk);rst_n=1;
  endtask
  task automatic stress_case(input int offered,turn,phase,sharing);
    mem_rsp_t result;mem_req_t held_request;mem_rsp_t held_response;
    int selected,left,watchdog,before_accept,before_memory,observed,rr,grants,writebacks_before;
    bit reached;
    reset_case();
    // Both private caches have a genuine dirty conflicting victim. The new
    // request's fill evicts that transferred victim from the tiny shared L2,
    // guaranteeing a real downstream writeback for either hart winner.
    put(0,RAM+64'h2000,64'h1111222233334444);
    put(1,RAM+64'h3000,64'h5555666677778888);
    selected=(turn+2)%3;
    access(selected,MEM_READ,selected==2?DMA_BASE+256:RAM+16,0,3,0,result);
    require(!result.error,"round-robin priming access succeeds");
    selected=winner(offered,turn);left=offered;rr=turn;grants=0;
    req[0]=candidate(0,sharing);req[1]=candidate(1,sharing);dma_req=candidate(2,sharing);
    hold_write_request=phase==2;hold_write_response=phase==3;
    hold_read_request=phase==4||(phase==0&&selected==2);hold_read_response=phase==5;
    manual_pause=phase==0&&selected<2?2'b11:2'b00;
    @(negedge clk);req_valid=2'(offered);dma_req_valid=offered[2];
    do @(posedge clk);while(!(dma_req_ready||(req_ready!=0)));
    observed=dma_req_ready?2:req_ready[1]?1:0;
    if(corrupt_grant)observed=(observed+1)%3;
    require(observed==selected&&$countones({dma_req_ready,req_ready})==1,"CPU06_B4_STRESS_GRANT independent RR winner");
    @(negedge clk);if(selected==2)dma_req_valid=0;else req_valid[selected]=0;
    left&=~(1<<selected);rr=(selected+1)%3;grants++;
    before_accept=accepted_count;before_memory=int'(mem_transactions);writebacks_before=int'(l2_writebacks);watchdog=0;reached=0;
    while(!reached&&watchdog<10000)begin
      case(phase)
        0:reached=selected==2?(mem_req_valid&&!mem_req_ready):
              ((int'(dut.state_q)==3||int'(dut.state_q)==7)&&dut.l1_rsp_valid!=0);
        1:reached=selected==2?dma_rsp_valid:rsp_valid[selected];
        2:reached=mem_req_valid&&!mem_req_ready&&mem_req.kind==MEM_WRITE;
        3:reached=memory_pending&&memory_request.kind==MEM_WRITE;
        4:reached=mem_req_valid&&!mem_req_ready&&mem_req.kind==MEM_READ;
        default:reached=memory_pending&&memory_request.kind==MEM_READ;
      endcase
      if(!reached)begin @(negedge clk);watchdog++;end
    end
    require(reached,$sformatf("requested live pressure phase %0d reached master=%0d mask=%0d sharing=%0d",phase,selected,offered,sharing));
    held_request=mem_req;held_response=selected==2?dma_rsp:rsp[selected];
    repeat(5)begin
      @(negedge clk);
      observed=accepted_count;if(corrupt_owner)observed++;
      require(observed==before_accept&&req_ready==0&&!dma_req_ready,"CPU06_B4_STRESS_OWNER no younger grant while resource full");
      require(int'(pending[0])+int'(pending[1])+int'(pending[2])==1,"exactly one accepted owner during pressure");
      if(phase==1)begin
        mem_rsp_t observation;observation=selected==2?dma_rsp:rsp[selected];
        if(corrupt_stability)observation.rdata^=1;
        require((selected==2?dma_rsp_valid:rsp_valid[selected])&&observation==held_response,"CPU06_B4_STRESS_STABILITY held client payload");
      end
      if(phase==2||phase==4||(phase==0&&selected==2))
        require(mem_req_valid&&!mem_req_ready&&mem_req==held_request,"held external request is stable");
      if(phase==3||phase==5)require(memory_pending&&!mem_rsp_valid,"accepted external owner retained while response delayed");
    end
    hold_read_request=0;hold_write_request=0;hold_read_response=0;hold_write_response=0;manual_pause=0;
    watchdog=0;
    while(!(selected==2?dma_rsp_valid:rsp_valid[selected])&&watchdog<10000)begin @(negedge clk);watchdog++;end
    require(watchdog<10000,"pressure released and owner response completed");
    if(phase==2||phase==3)require(l2_writebacks>64'(writebacks_before),"dirty victim produced actual writeback");
    if(phase>=2)require(mem_transactions>32'(before_memory),"external pressure made checked physical progress");
    if(selected==2)dma_rsp_ready=1;else rsp_ready[selected]=1;
    @(negedge clk);rsp_ready=0;dma_rsp_ready=0;
    while(left!=0)begin
      selected=winner(left,rr);watchdog=0;
      do begin @(posedge clk);watchdog++;require(watchdog<10000,"queued requester eventually granted");end while(!(dma_req_ready||req_ready!=0));
      observed=dma_req_ready?2:req_ready[1]?1:0;
      require(observed==selected,"subsequent RR grant matches remaining offered set");
      @(negedge clk);if(selected==2)dma_req_valid=0;else req_valid[selected]=0;
      left&=~(1<<selected);rr=(selected+1)%3;grants++;
      do begin @(posedge clk);watchdog++;require(watchdog<20000,"queued response eventually returns");end while(!(selected==2?dma_rsp_valid:rsp_valid[selected]));
      @(negedge clk);if(selected==2)dma_rsp_ready=1;else rsp_ready[selected]=1;
      @(negedge clk);rsp_ready=0;dma_rsp_ready=0;
    end
    require(grants==$countones(3'(offered))&&!pending[0]&&!pending[1]&&!pending[2],"every offered owner completes exactly once");
    // Explicit post-contention reads observe all modified/shared bytes through
    // the other private cache and the same independent coherence ledger.
    read_check(0,RAM+64'h4000,model_word(RAM+64'h4000));
    read_check(1,RAM+64'h4008,model_word(RAM+64'h4008));
    cells++;$display("CPU06_B4_STRESS_CELL mask=%0d rr=%0d phase=%0d sharing=%0d winner=%0d",offered,turn,phase,sharing,winner(offered,turn));
  endtask
  initial begin
    req_valid=0;rsp_ready=0;req[0]='0;req[1]='0;dma_req_valid=0;dma_rsp_ready=0;dma_req='0;
    reservation_clear=0;quiesce=0;manual_pause=0;injection_armed=0;fail_write=0;fail_address=0;
    checks=0;transactions=0;reads=0;writes=0;lr_count=0;sc_pass=0;sc_fail=0;
    interventions=0;invalidations=0;errors=0;mem_transactions=0;litmus_checks=0;
    expected_serial=0;amo32_seen=0;amo64_seen=0;mutate_data=0;mutate_permission=0;mutation_used=0;
    seed=1;max_delay=0;accepted_count=0;cells=0;
    hold_read_request=0;hold_write_request=0;hold_read_response=0;hold_write_response=0;
    corrupt_grant=$test$plusargs("CORRUPT_STRESS_GRANT");corrupt_owner=$test$plusargs("CORRUPT_STRESS_OWNER");
    corrupt_stability=$test$plusargs("CORRUPT_STRESS_STABILITY");
    for(int offered=1;offered<8;offered++)for(int turn=0;turn<3;turn++)for(int phase=0;phase<6;phase++)
      if(phase<2||phase>3||winner(offered,turn)<2)for(int sharing=0;sharing<4;sharing++)stress_case(offered,turn,phase,sharing);
    require(cells==448,"complete reachable pressure/grant/sharing product");
    $display("CPU06_B4_STRESS_PASS cells=%0d checks=%0d transactions=%0d external=%0d interventions=%0d",cells,checks,transactions,mem_transactions,interventions);$finish;
  end
endmodule
