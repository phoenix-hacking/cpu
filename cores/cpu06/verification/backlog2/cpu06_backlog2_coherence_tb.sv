`timescale 1ns/1ps
module cpu06_backlog2_coherence_tb;
  // The active BFM and passive ledger use ordered blocking updates; this is
  // verification code, not clocked RTL storage.
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu06_pkg::*;
  import cpu06_litmus_pkg::*;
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
  int hold_response=0;
  bit track_dirty=0,data_seen,ack_seen;int transferred_beats;int dirty_owner;logic[127:0] dirty_expected;
  assign snoop_pause=manual_pause;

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
    if(!condition) $fatal(1,"CPU06_CHECK %s",reason);
  endtask

  always @(negedge clk) mem_req_ready=rst_n&&!memory_pending&&!mem_rsp_valid&&
    (max_delay==0||cycles%7!=2);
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
          pending[h]=1; accepted[h]=req[h];
        end
        if(rsp_valid[h]&&rsp_ready[h]) begin
          require(pending[h]&&rsp[h].id==accepted[h].id,"response owner and ID");
          pending[h]=0;
        end
      end
      if(dma_req_valid&&dma_req_ready) begin
        require(!pending[2],"one DMA request outstanding"); pending[2]=1; accepted[2]=dma_req;
      end
      if(dma_rsp_valid&&dma_rsp_ready) begin
        require(pending[2]&&dma_rsp.id==accepted[2].id,"DMA response identity"); pending[2]=0;
      end
      if(mem_rsp_valid&&mem_rsp_ready) mem_rsp_valid<=0;
      if(mem_req_valid&&mem_req_ready) begin
        memory_request=mem_req; memory_pending=1;
        memory_delay=max_delay==0?0:(cycles*7+seed)% (max_delay+1);
        memory_error=injection_armed&&mem_req.addr==fail_address&&
          (mem_req.kind==MEM_WRITE)==fail_write;
        if(memory_error) injection_armed=0;
        mem_transactions++;
      end else if(memory_pending&&!mem_rsp_valid) begin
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
    if(rst_n) begin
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
    repeat(hold_response) @(posedge clk);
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
  always @(posedge clk)if(rst_n&&track_dirty)begin
    if(int'(dut.state_q)==7&&dut.l1_rsp_valid[dirty_owner]&&dut.l1_rsp_ready[dirty_owner])begin
      require(!data_seen&&dut.l1_rsp[dirty_owner].entry.data==dirty_expected,"dirty-data phase returns newest complete line");
      data_seen=1;
    end
    if(dut.l2_rsp_valid&&dut.l2_rsp_ready)begin
      require(data_seen&&!ack_seen,"dirty transfer follows data and precedes change acknowledgment");transferred_beats++;
    end
    if(int'(dut.state_q)==9&&dut.l1_rsp_valid[dirty_owner]&&dut.l1_rsp_ready[dirty_owner])begin
      require(data_seen&&transferred_beats==2&&!ack_seen,"change acknowledgment follows both completed dirty-transfer beats");ack_seen=1;
    end
  end
  task automatic cold;
    @(negedge clk);rst_n=0;req_valid=0;rsp_ready=0;manual_pause=0;quiesce=0;
    repeat(3)@(negedge clk);physical.delete();architectural.delete();expected_serial=0;
    for(int h=0;h<2;h++)reservation_valid[h]=0;
    rst_n=1;@(negedge clk);
  endtask
  function automatic int line_state(input int h,input logic[63:0] address);
    int index;index=int'(address[5:4]);
    return cache_state[h][index].base==(address&~64'd15)?int'(cache_state[h][index].state):0;
  endfunction
  task automatic stable(input int state_pair,input logic[63:0] address);
    cold();
    case(state_pair)
      0:;
      1:read_check(0,address,model_word(address));
      2:read_check(1,address,model_word(address));
      3:begin read_check(0,address,model_word(address));read_check(1,address,model_word(address));end
      4:put(0,address,64'h99aa55cc01234567);
      5:put(1,address,64'hbbcc778823456789);
      default:$fatal(1,"B2_BAD_STATE");
    endcase
    require(line_state(0,address)==(state_pair==1||state_pair==3?1:state_pair==4?2:0)&&
            line_state(1,address)==(state_pair==2||state_pair==3?1:state_pair==5?2:0),"exact stable-state setup");
  endtask
  task automatic hold_ack(input int phase,input int hart,input int duration);
    l1_rsp_t saved;int guard;
    guard=0;
    while(!(int'(dut.state_q)==phase&&dut.l1_rsp_valid[hart]))begin
      @(negedge clk);guard++;require(guard<2000,"targeted held-ack phase reached");
    end
    manual_pause[hart]=1;#1;saved=dut.l1_rsp[hart];
    repeat(duration)begin
      @(negedge clk);#1;
      require(dut.l1_rsp_valid[hart]&&!dut.l1_rsp_ready[hart]&&dut.l1_rsp[hart]==saved,"atomic data/ack retained exactly while blocked");
    end
    manual_pause[hart]=0;
  endtask
  initial begin
    mem_rsp_t result;logic[4:0] operations[9];int cells,duration;
    logic[63:0] address,interference,prior;int size;bit success;
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));
    mutate_data=$test$plusargs("MUTATE_DIRTY_DATA");mutate_permission=0;mutation_used=0;
    operations='{0,1,4,8,12,16,20,24,28};cells=0;
    req_valid=0;rsp_ready=0;req[0]='0;req[1]='0;dma_req_valid=0;dma_rsp_ready=0;dma_req='0;
    reservation_clear=0;quiesce=0;manual_pause=0;injection_armed=0;fail_write=0;fail_address=0;
    checks=0;transactions=0;reads=0;writes=0;lr_count=0;sc_pass=0;sc_fail=0;
    interventions=0;invalidations=0;errors=0;mem_transactions=0;litmus_checks=0;
    expected_serial=0;amo32_seen=0;amo64_seen=0;
    for(int h=0;h<3;h++)next_id[h]=16'hfffe;
    for(int h=0;h<2;h++)begin reservation_valid[h]=0;reservation_addr[h]=0;reservation_size[h]=0;end
    repeat(4)@(negedge clk);rst_n=1;
    for(int initiator=0;initiator<2;initiator++)for(int state_pair=0;state_pair<6;state_pair++)
      for(int request_kind=0;request_kind<5;request_kind++)for(int order=0;order<3;order++)begin
        hold_response=order==0?0:order==1?1:7;stable(state_pair,RAM);
        access(initiator,mem_kind_t'(request_kind),RAM,64'h8765432101234567,3,0,result);
        require(!result.error,"all stable-state request classes complete");
        if(request_kind==3)require(!result.sc_success,"SC without reservation rejects without ownership change");
        if(request_kind==1||request_kind==4)require(line_state(initiator,RAM)==2&&line_state(1-initiator,RAM)==0,"write acquires exclusive dirty ownership");
        if(request_kind==0||request_kind==2)require(line_state(initiator,RAM)!=0,"read/LR retains an allowed copy");
        $display("B2_CELL group=stable key=%0d/%0d/%0d/%0d",initiator,state_pair,request_kind,order);cells++;
      end
    for(int owner=0;owner<2;owner++)for(int requester=0;requester<2;requester++)for(int phase_class=0;phase_class<4;phase_class++)
      if(owner!=requester||phase_class==0)for(int delay_class=0;delay_class<3;delay_class++)if(phase_class!=0||delay_class==0)begin
        stable(owner==0?4:5,RAM);prior=model_word(RAM);
        require(physical_word(RAM)!=prior,"dirty data differs from backing memory before read");
        duration=delay_class==0?1:delay_class==1?2:9;dirty_owner=owner;
        dirty_expected={model_word(RAM+8),model_word(RAM)};data_seen=0;ack_seen=0;transferred_beats=0;
        track_dirty=owner!=requester;
        fork
          begin if(phase_class[0])hold_ack(7,owner,duration);end
          begin if(phase_class[1])hold_ack(9,owner,duration);end
          read_check(requester,RAM,prior);
        join
        if(owner!=requester)require(data_seen&&ack_seen&&transferred_beats==2,"complete observed dirty-data/transfer/change-ack ordering");
        track_dirty=0;
        require(line_state(owner,RAM)==(owner==requester?2:1),"dirty owner final permission");
        $display("B2_CELL group=dirty key=%0d/%0d/%0d/%0d",owner,requester,phase_class,delay_class);cells++;
      end
    // Eleven interfering atomic kinds: LR, all nine AMOs and successful SC. Setup distinguishes
    // requester M, requester-only S, and both S. Nearby traffic is an actually
    // completed independent-granule request, not an assumed background event.
    for(int owner=0;owner<2;owner++)for(int lane=0;lane<3;lane++)for(int kind=0;kind<11;kind++)
      for(int overlap=0;overlap<3;overlap++)for(int ownership=0;ownership<3;ownership++)begin
        cold();address=RAM+(lane==1?4:0);size=lane==2?3:2;
        if(ownership==0)put(owner,RAM,64'h800000007fffffff);
        else read_check(owner,RAM,model_word(RAM));
        if(ownership==2)read_check(1-owner,RAM,model_word(RAM));
        access(owner,MEM_LR,address,0,size,0,result);
        require(line_state(owner,RAM)==(ownership==0?2:1)&&line_state(1-owner,RAM)==(ownership==2?1:0),"reservation ownership setup observed");
        interference=overlap==0?address:overlap==1?RAM+8:RAM+16;
        if(kind==10)begin
          access(1-owner,MEM_LR,interference,0,size,0,result);
          access(1-owner,MEM_SC,interference,64'h80000001,size,0,result);
          require(!result.error&&result.sc_success,"peer conditional store succeeds with its fresh reservation");
        end else access(1-owner,kind==0?MEM_LR:MEM_AMO,interference,64'h80000001,size,kind==0?5'd0:operations[kind-1],result);
        require(!result.error,"competing atomic succeeds with independent old/new byte checks");
        read_check(1-owner,RAM+64'h70,model_word(RAM+64'h70));
        success=kind==0||overlap==2;
        access(owner,MEM_SC,address,64'hdeadc0de87654321,size,0,result);
        require(!result.error&&result.sc_success==success,"SC outcome matches atomic overlap class");
        access(owner,MEM_LR,address,0,size,0,result);
        access(owner,MEM_SC,address,64'habcd123456789abc,size,0,result);
        require(!result.error&&result.sc_success,"fresh LR/SC succeeds after finite interference stops");
        read_check(1-owner,RAM,model_word(RAM));
        $display("B2_CELL group=atomic key=%0d/%0d/%0d/%0d/%0d",owner,lane,kind,overlap,ownership);cells++;
      end
    if(mutate_data&&!mutation_used)$fatal(1,"CPU06_B2_MUTATION_MISSED");
    $display("B2_PASS cells=%0d checks=%0d",cells,checks);$finish;
  end
endmodule
