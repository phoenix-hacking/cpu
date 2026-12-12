`timescale 1ns/1ps
module cpu11_serial_fabric_model(
  input logic clk,rst_n,
  input logic core_valid,output logic core_ready,input cpu05_pkg::mem_req_t core_req,
  output logic core_rsp_valid,input logic core_rsp_ready,output cpu05_pkg::mem_rsp_t core_rsp,
  input logic peer_valid,output logic peer_ready,input cpu05_pkg::mem_req_t peer_req,
  output logic peer_rsp_valid,input logic peer_rsp_ready,output cpu05_pkg::mem_rsp_t peer_rsp,
  input logic core_reservation_clear
);
  // The active BFM and passive ledger use ordered blocking updates; this is
  // verification code, not clocked RTL storage.
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu06_pkg::*;
  localparam int L1_LINES=4,L2_LINES=8;
  localparam logic [63:0] RAM=64'h8000_0000;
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
  int unsigned seed=1,max_delay=0;
  logic [8:0] amo32_seen,amo64_seen;
  longint unsigned expected_serial;
  bit memory_pending,injection_armed,fail_write;
  logic [63:0] fail_address;
  mem_req_t memory_request;
  bit memory_error;
  int unsigned memory_delay;
  bit mutate_data,mutate_permission;
  bit mutation_used;

  assign req_valid={peer_valid,core_valid};assign req[0]=core_req;assign req[1]=peer_req;
  assign core_ready=req_ready[0];assign peer_ready=req_ready[1];
  assign core_rsp_valid=rsp_valid[0];assign peer_rsp_valid=rsp_valid[1];assign core_rsp=rsp[0];assign peer_rsp=rsp[1];
  assign rsp_ready={peer_rsp_ready,core_rsp_ready};assign reservation_clear={1'b0,core_reservation_clear};
  assign quiesce=0;assign manual_pause=0;assign dma_req_valid=0;assign dma_req='0;assign dma_rsp_ready=1;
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
    return a==64'h80000100 ?8'd17:8'd0;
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
    if(!condition) $fatal(1,"CPU11_SERIAL_FABRIC_CHECK %s",reason);
  endtask

  always @(negedge clk) mem_req_ready=rst_n&&!memory_pending&&!mem_rsp_valid&&
    (max_delay==0||cycles%7!=2);
  always @(posedge clk) begin
    if(!rst_n) begin
      checks=0;transactions=0;reads=0;writes=0;lr_count=0;sc_pass=0;sc_fail=0;interventions=0;invalidations=0;errors=0;mem_transactions=0;litmus_checks=0;
      expected_serial=0;amo32_seen=0;amo64_seen=0;physical.delete();architectural.delete();
      injection_armed=0;fail_write=0;fail_address=0;mutate_data=0;mutate_permission=0;mutation_used=0;
      for(int h=0;h<2;h++)begin reservation_valid[h]=0;reservation_addr[h]=0;reservation_size[h]=0;end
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

endmodule
