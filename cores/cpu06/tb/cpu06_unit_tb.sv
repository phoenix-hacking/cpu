`timescale 1ns/1ps
module cpu06_unit_tb;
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
  initial begin
    mem_rsp_t result,r0,r1;
    logic [4:0] operations[9];
    logic [63:0] sb0,sb1;
    void'($value$plusargs("SEED=%d",seed));
    void'($value$plusargs("MAX_DELAY=%d",max_delay));
    mutate_data=$test$plusargs("MUTATE_DIRTY_DATA");
    mutate_permission=$test$plusargs("MUTATE_PERMISSION"); mutation_used=0;
    operations='{0,1,4,8,12,16,20,24,28};
    req_valid=0; rsp_ready=0; req[0]='0; req[1]='0;
    dma_req_valid=0; dma_rsp_ready=0; dma_req='0;
    reservation_clear=0; quiesce=0; manual_pause=0;
    injection_armed=0; fail_write=0; fail_address=0;
    checks=0; transactions=0; reads=0; writes=0; lr_count=0; sc_pass=0; sc_fail=0;
    interventions=0; invalidations=0; errors=0; mem_transactions=0; litmus_checks=0;
    expected_serial=0; amo32_seen=0; amo64_seen=0;
    for(int h=0;h<3;h++) next_id[h]=16'hfffe;
    for(int h=0;h<2;h++) begin reservation_valid[h]=0; reservation_addr[h]=0; reservation_size[h]=0; end
    repeat(4) @(negedge clk); rst_n=1;

    read_check(0,RAM,model_word(RAM)); read_check(1,RAM,model_word(RAM));
    put(0,RAM,7); read_check(0,RAM,7); read_check(1,RAM,7);
    put(1,RAM,9); read_check(0,RAM,9);
    for(int n=0;n<12;n++) put(n%2,RAM+64'(n*64),64'h8000_0000_0000_0100+64'(n));
    for(int n=0;n<12;n++) read_check(1-n%2,RAM+64'(n*64),64'h8000_0000_0000_0100+64'(n));
    for(int sz=2;sz<=3;sz++) for(int op=0;op<9;op++) begin
      put(0,RAM+16,64'h8000_0000_7fff_ffff);
      access(1,MEM_AMO,RAM+16+(sz==2?4:0),64'hffff_ffff_8000_0001,sz,operations[op],result);
      require(!result.error,"every AMO kind and width succeeds");
      read_check(0,RAM+16,model_word(RAM+16));
    end
    access(0,MEM_LR,RAM+32,0,3,0,result);
    access(0,MEM_SC,RAM+32,123,3,0,result); require(result.sc_success,"uncontended SC succeeds");
    access(0,MEM_LR,RAM+32,0,3,0,result); put(1,RAM+40,456);
    access(0,MEM_SC,RAM+32,999,3,0,result); require(!result.sc_success,"peer write within granule invalidates");
    access(0,MEM_LR,RAM+32,0,3,0,result);
    @(negedge clk); reservation_clear[0]=1; @(negedge clk); reservation_clear[0]=0;
    access(0,MEM_SC,RAM+32,999,3,0,result); require(!result.sc_success,"architectural clear invalidates");
    access(1,MEM_LR,RAM+32,0,2,0,result);
    access(1,MEM_SC,RAM+36,999,2,0,result); require(!result.sc_success,"different SC address fails");
    access(1,MEM_LR,RAM+36,0,2,0,result);
    access(1,MEM_SC,RAM+36,64'h8000_0001,2,0,result); require(result.sc_success,"upper-word SC succeeds");
    // Every implemented reservation invalidation path is checked on each hart
    // and each W-low/W-high/D lane. The peer may disturb the first attempt;
    // then interference stops and a fresh LR/SC must make progress under this
    // fixture's finite, fair memory and response delays.
    for(int owner=0;owner<2;owner++)for(int lane=0;lane<3;lane++)for(int cause=0;cause<10;cause++)begin
      logic [63:0] address,sc_address;
      int size,sc_size;
      bit expect_success;
      size=lane==2?3:2;sc_size=size;
      address=RAM+64'h6000+(lane==1?4:0);sc_address=address;
      expect_success=cause inside {0,3,9};
      put(owner,RAM+64'h6000,64'h0123456789abcdef);
      access(owner,MEM_LR,address,0,size,0,result);
      require(!result.error,"reservation setup succeeds");
      case(cause)
        0:begin end // No interference.
        1:begin
          access(1-owner,MEM_WRITE,address,64'h81000001,size,0,result);
          require(!result.error,"peer same-address interference");
        end
        2:put(1-owner,RAM+64'h6008,64'h4567); // Same 16-byte granule.
        3:put(1-owner,RAM+64'h6010,64'h6789); // Independent granule.
        4:begin
          access(1-owner,MEM_AMO,address,1,size,0,result);
          require(!result.error,"peer atomic interference");
        end
        5:begin
          @(negedge clk);reservation_clear[owner]=1;
          @(negedge clk);reservation_clear[owner]=0;
        end
        6:sc_address=address+8; // Same reservation granule, different bytes.
        7:begin sc_address=RAM+64'h6000;sc_size=lane==2?2:3;end
        8:begin
          @(negedge clk);quiesce[owner]=1;
          wait(quiesce_done[owner]||quiesce_error[owner]);
          require(quiesce_done[owner]&&!quiesce_error[owner],"reservation quiesce completes");
          @(negedge clk);quiesce[owner]=0;
          repeat(3)@(negedge clk);
        end
        9:begin
          access(1-owner,MEM_READ,address,0,size,0,result);
          require(!result.error,"peer read preserves reservation");
        end
        default:$fatal(1,"CPU06_LRSC_CAUSE");
      endcase
      access(owner,MEM_SC,sc_address,64'hfedcba9876543210,sc_size,0,result);
      require(!result.error&&result.sc_success==expect_success,"SC agrees with explicit interference class");
      read_check(1-owner,RAM+64'h6000,model_word(RAM+64'h6000));
      access(owner,MEM_LR,address,0,size,0,result);
      access(owner,MEM_SC,address,64'h76543210fedcba98,size,0,result);
      require(!result.error&&result.sc_success,"fresh uncontended LR/SC progresses after interference stops");
      lrsc_retry_successes++;
      read_check(1-owner,RAM+64'h6000,model_word(RAM+64'h6000));
      require(!lrsc_cross_seen[owner][lane][cause],"unique LR/SC contract cell");
      lrsc_cross_seen[owner][lane][cause]=1;lrsc_cross_cells++;
      $display("CPU06_LRSC_CELL owner=%0d lane=%0d interference=%0d retry=1",owner,lane,cause);
    end
    foreach(lrsc_cross_seen[h,l,c])require(lrsc_cross_seen[h][l][c],"every LR/SC hart/lane/interference cell exercised");
    require(lrsc_cross_cells==60&&lrsc_retry_successes==60,"LR/SC matrix and bounded-progress nonvacuity");
    put(0,RAM+48,0);
    fork worker(0,24,RAM+48); worker(1,24,RAM+48); join
    read_check(0,RAM+48,48);
    for(int trial=0;trial<12;trial++) begin
      put(0,RAM+2048,0); put(0,RAM+2064,0);
      fork
        begin put(0,RAM+2048,1); access(0,MEM_READ,RAM+2064,0,3,0,r0); end
        begin put(1,RAM+2064,1); access(1,MEM_READ,RAM+2048,0,3,0,r1); end
      join
      sb0=r0.rdata; sb1=r1.rdata;
      require(allowed(STORE_BUFFERING,1,1'(sb0),1'(sb1)),"ordered store-buffering forbidden outcome");
      require(allowed(STORE_BUFFERING,0,1'(sb0),1'(sb1)),"RVWMO store-buffering allowed outcome");
      litmus_checks+=2;
    end
    put(0,RAM+2080,0); put(0,RAM+2096,0);
    fork
      begin put(0,RAM+2080,1); put(0,RAM+2096,1); end
      begin
        do access(1,MEM_READ,RAM+2096,0,3,0,r1); while(r1.rdata==0);
        access(1,MEM_READ,RAM+2080,0,3,0,r0);
      end
    join
    require(allowed(MESSAGE_PASSING,1,1'(r1.rdata),1'(r0.rdata)),"message passing preserves payload");
    litmus_checks++;
    access(0,MEM_WRITE,MSIP_BASE+4,1,2,0,result); require(msip[1],"IPI set");
    access(1,MEM_WRITE,MSIP_BASE+4,0,2,0,result); require(!msip[1],"IPI acknowledge");
    access(2,MEM_WRITE,DMA_BASE,64'hdecafbad12345678,3,0,result); require(!result.error,"DMA allowed window");
    read_check(0,DMA_BASE,64'hdecafbad12345678);
    access(2,MEM_READ,RAM,0,3,0,result); require(result.error,"DMA cached-RAM firewall");
    access(0,MEM_AMO,DMA_BASE,1,3,0,result); require(result.error,"unsupported MMIO atomic faults");
    access(0,MEM_READ,RAM+1,0,3,0,result); require(result.error,"misaligned request faults");
    // A failed refill must not install partial data or poison another line.
    @(negedge clk); injection_armed=1; fail_write=0; fail_address=RAM+4096+8;
    access(0,MEM_READ,RAM+4096,0,3,0,result); require(result.error,"second refill beat error");
    read_check(1,RAM+4096,model_word(RAM+4096));
    // Quiesce transfers every dirty private line into L2 before acknowledgment.
    put(0,RAM+8192,64'h1122334455667788);
    @(negedge clk); quiesce[0]=1;
    wait(quiesce_done[0]||quiesce_error[0]);
    require(quiesce_done[0]&&!quiesce_error[0],"dirty quiesce completes");
    for(int n=0;n<L1_LINES;n++) require(cache_state[0][n].state==MSI_I,"quiesced hart has no private ownership");
    read_check(1,RAM+8192,64'h1122334455667788);
    @(negedge clk); quiesce[0]=0;
    repeat(4) @(negedge clk);
    // Joint cold reset resets memory and all cache/transaction ownership.
    @(negedge clk); rst_n=0;
    repeat(4) @(negedge clk);
    physical.delete(); architectural.delete(); expected_serial=0;
    for(int h=0;h<2;h++) reservation_valid[h]=0;
    rst_n=1;
    put(0,RAM+12288,64'h1122334455667788);
    put(0,RAM+12296,64'h8877665544332211);
    @(negedge clk); quiesce[0]=1;
    wait(quiesce_done[0]||quiesce_error[0]);
    require(quiesce_done[0]&&!quiesce_error[0],"second dirty quiesce completes");
    @(negedge clk); injection_armed=1; fail_write=1; fail_address=RAM+12296;
    access(1,MEM_READ,RAM+12544,0,3,0,result);
    require(result.error&&!injection_armed,"second dirty writeback beat fails");
    read_check(1,RAM+12288,64'h1122334455667788);
    read_check(1,RAM+12296,64'h8877665544332211);
    read_check(1,RAM+12544,model_word(RAM+12544));
    read_check(1,RAM+12288,64'h1122334455667788);
    require(physical_word(RAM+12296)==64'h8877665544332211,"retry preserves failed dirty victim");
    @(negedge clk); quiesce[0]=0;
    require(amo32_seen=='1&&amo64_seen=='1,"all nine AMOs in both widths");
    require(interventions>=10&&invalidations>=10&&l2_writebacks>0,"coherence mechanisms exercised");
    require(sc_pass>=2&&sc_fail>=3&&errors>=4,"atomic and fault goals exercised");
    if((mutate_data||mutate_permission)&&!mutation_used) $fatal(1,"CPU06_MUTATION_NOT_EXERCISED");
    $display("CPU06_UNIT_PASS checks=%0d transactions=%0d reads=%0d writes=%0d lr=%0d sc_success=%0d sc_failure=%0d interventions=%0d invalidations=%0d errors=%0d memory_transactions=%0d litmus=%0d amo32=%03x amo64=%03x lrsc_cross_cells=%0d lrsc_retry_successes=%0d",checks,transactions,reads,writes,lr_count,sc_pass,sc_fail,interventions,invalidations,errors,mem_transactions,litmus_checks,amo32_seen,amo64_seen,lrsc_cross_cells,lrsc_retry_successes);
    $finish;
  end
endmodule
