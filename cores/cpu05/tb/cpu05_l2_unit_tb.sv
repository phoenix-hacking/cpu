`timescale 1ns/1ps
module cpu05_l2_unit_tb;
  import cpu05_pkg::*;
  /* verilator lint_off BLKSEQ */
  localparam logic [63:0] RAM=64'h8000_0000,IO=64'h1000_0000;
  bit clk; initial begin clk=0; forever #5 clk=~clk; end
  logic rst_n=0,req_valid,req_ready,rsp_valid,rsp_ready,clear,flush,flush_done,flush_error;
  mem_req_t req,mem_req,pending_req; mem_rsp_t rsp,mem_rsp;
  logic mem_req_valid,mem_req_ready,mem_rsp_valid,mem_rsp_ready;
  logic [63:0] hits,misses,writebacks;
  byte unsigned memory[longint unsigned],model[longint unsigned];
  logic [63:0] device_word,expected_device;
  logic [63:0] fail_address,reserved_addr;
  logic [2:0] reserved_size;
  bit armed,fail_write,pending_error,pending,reserved;
  int unsigned delay_count,cycles,checks,transactions,external_requests,mmio_writes;
  int unsigned seed=1,max_delay=7,amo_count,sc_successes,sc_failures,error_count;
  bit amo_cross_seen[9][3][5][5][2];
  int unsigned amo_cross_cells=0;
  logic [15:0] sequence_id;
  cpu05_l2 #(.LINES(4)) dut(
    .clk_i(clk),.rst_ni(rst_n),.req_valid_i(req_valid),.req_ready_o(req_ready),.req_i(req),
    .rsp_valid_o(rsp_valid),.rsp_ready_i(rsp_ready),.rsp_o(rsp),.reservation_clear_i(clear),
    .flush_i(flush),.flush_done_o(flush_done),.flush_error_o(flush_error),
    .mem_req_valid_o(mem_req_valid),.mem_req_ready_i(mem_req_ready),.mem_req_o(mem_req),
    .mem_rsp_valid_i(mem_rsp_valid),.mem_rsp_ready_o(mem_rsp_ready),.mem_rsp_i(mem_rsp),
    .hit_count_o(hits),.miss_count_o(misses),.writeback_count_o(writebacks));
  function automatic logic [63:0] mem_read(input logic [63:0] address);
    logic [63:0] v; v=0;
    for(int b=0;b<8;b++)if(memory.exists((address&~64'd7)+64'(b))!=0)
      v[b*8+:8]=memory[(address&~64'd7)+64'(b)];
    return v;
  endfunction
  function automatic logic [63:0] model_read(input logic [63:0] address);
    logic [63:0] v; v=0;
    for(int b=0;b<8;b++)if(model.exists((address&~64'd7)+64'(b))!=0)
      v[b*8+:8]=model[(address&~64'd7)+64'(b)];
    return v;
  endfunction
  function automatic logic [63:0] operation(input logic [4:0] code,
      input logic [63:0] x,y,input bit word_operation);
    logic [63:0] z;
    logic [31:0] a,b,c;
    a=x[31:0]; b=y[31:0]; c=0; z=0;
    case(code)
      0:begin z=x+y;c=a+b;end
      1:begin z=y;c=b;end
      4:begin z=x^y;c=a^b;end
      8:begin z=x|y;c=a|b;end
      12:begin z=x&y;c=a&b;end
      16:begin z=$signed(x)<$signed(y)?x:y;c=$signed(a)<$signed(b)?a:b;end
      20:begin z=$signed(x)>$signed(y)?x:y;c=$signed(a)>$signed(b)?a:b;end
      24:begin z=x<y?x:y;c=a<b?a:b;end
      28:begin z=x>y?x:y;c=a>b?a:b;end
      default:$fatal(1,"CPU05_L2_UNKNOWN_REFERENCE_OPERATION");
    endcase
    return word_operation?{32'b0,c}:z;
  endfunction
  // Operand categories are chosen independently of the operation decoder.
  // They distinguish unsigned ordering from signed ordering at both widths.
  function automatic logic [63:0] boundary_value(input int category,input bit word_operation);
    case(category)
      0:return 0;
      1:return 1;
      2:return word_operation ? 64'h000000007fffffff : 64'h7fffffffffffffff;
      3:return word_operation ? 64'h0000000080000000 : 64'h8000000000000000;
      4:return word_operation ? 64'h00000000ffffffff : 64'hffffffffffffffff;
      default:$fatal(1,"CPU05_AMO_CATEGORY");
    endcase
    return 0;
  endfunction
  task automatic check(input bit condition,input string why);
    checks++; if(!condition)$fatal(1,"CPU05_L2_CHECK %s",why);
  endtask
  always @(negedge clk) mem_req_ready=rst_n&&!pending&&!mem_rsp_valid&&
    (max_delay==0||cycles%5!=1);
  always @(posedge clk) begin
    if(!rst_n)begin pending=0;mem_rsp_valid<=0;mem_rsp<='0;cycles=0;end
    else begin
      cycles++;if(cycles>500000)$fatal(1,"CPU05_L2_TIMEOUT");
      if(mem_rsp_valid&&mem_rsp_ready)mem_rsp_valid<=0;
      if(mem_req_valid&&mem_req_ready)begin
        pending_req=mem_req;pending=1;
        pending_error=armed&&mem_req.addr==fail_address&&(mem_req.kind==MEM_WRITE)==fail_write;
        if(pending_error)armed=0;
        delay_count=max_delay==0?0:(cycles*3+seed)%(max_delay+1);
        external_requests++;
      end else if(pending&&!mem_rsp_valid)begin
        if(delay_count!=0)delay_count--;
        else begin
          mem_rsp<='0;mem_rsp.id<=pending_req.id;mem_rsp.error<=pending_error;
          mem_rsp.rdata<=pending_req.addr==IO?device_word:mem_read(pending_req.addr);
          if(pending_req.kind==MEM_WRITE&&!pending_error)begin
            if(pending_req.addr==IO)begin
              for(int b=0;b<8;b++)if(pending_req.wstrb[b])device_word[b*8+:8]=pending_req.wdata[b*8+:8];
              mmio_writes++;
            end else for(int b=0;b<8;b++)if(pending_req.wstrb[b])
              memory[(pending_req.addr&~64'd7)+64'(b)]=pending_req.wdata[b*8+:8];
          end
          mem_rsp_valid<=1;pending=0;
        end
      end
    end
  end
  task automatic transact(input mem_kind_t kind,input logic [63:0] address,value,
      input int size,input logic [4:0] amo,input bit expect_error=0);
    mem_req_t r;mem_rsp_t actual;
    logic [63:0] old_value,new_value,arithmetic;
    mem_rsp_t held_response;
    bit succeeds,writes;
    int wait_cycles;
    old_value=address==IO?expected_device:model_read(address);new_value=old_value;
    succeeds=kind==MEM_SC&&reserved&&reserved_addr==address&&reserved_size==3'(size);
    writes=kind inside {MEM_WRITE,MEM_AMO} || succeeds;
    r='0;r.addr=address;r.kind=kind;r.size=3'(size);r.amo=amo;r.id=sequence_id++;
    r.wdata=value<<(address[2:0]*8);
    r.wstrb=(kind inside {MEM_WRITE,MEM_SC,MEM_AMO})?8'(((64'd1<<(1<<size))-1)<<address[2:0]):0;
    if(kind==MEM_AMO)begin
      arithmetic=operation(amo,old_value>>(address[2:0]*8),value,size==2);
      if(size==2)begin
        if(address[2])new_value[63:32]=arithmetic[31:0];else new_value[31:0]=arithmetic[31:0];
      end else new_value=arithmetic;
    end else if(writes)for(int b=0;b<8;b++)if(r.wstrb[b])new_value[b*8+:8]=r.wdata[b*8+:8];
    @(negedge clk);req=r;req_valid=1;
    wait_cycles=0;
    do begin @(posedge clk);wait_cycles++;check(wait_cycles<10000,"request progress");end while(!req_ready);
    @(negedge clk);req_valid=0;
    do begin @(posedge clk);wait_cycles++;check(wait_cycles<10000,"response progress");end while(!rsp_valid);
    held_response=rsp;
    repeat(3)begin
      @(posedge clk);
      check(rsp_valid&&rsp==held_response,"response remains stable under backpressure");
    end
    @(negedge clk);rsp_ready=1;
    @(posedge clk);actual=rsp;
    @(negedge clk);rsp_ready=0;
    check(actual.id==r.id,"response identity");check(actual.error==expect_error,"expected memory error");
    transactions++;
    if(expect_error)begin reserved=0;error_count++;end
    else begin
      if(kind inside {MEM_READ,MEM_LR,MEM_AMO})check(actual.rdata==old_value,"old value returned exactly");
      if(kind==MEM_SC)begin
        check(actual.sc_success==succeeds,"SC result");reserved=0;
        if(succeeds)sc_successes++;else sc_failures++;
      end
      if(writes)begin
        if(address==IO)expected_device=new_value;
        else for(int b=0;b<8;b++)model[(address&~64'd7)+64'(b)]=new_value[b*8+:8];
        if(reserved_addr[63:4]==address[63:4])reserved=0;
      end
      if(kind==MEM_LR)begin reserved=1;reserved_addr=address;reserved_size=3'(size);end
      if(kind==MEM_AMO)amo_count++;
    end
  endtask
  task automatic flush_cache(input bit expect_error=0);
    int watchdog;
    @(negedge clk);flush=1;reserved=0;watchdog=0;
    do begin @(posedge clk);watchdog++;check(watchdog<10000,"flush progress");end while(!flush_done);
    check(flush_error==expect_error,"flush error status");
    @(negedge clk);flush=0;
    repeat(2)@(negedge clk);
  endtask
  initial begin
    logic [4:0] ops[9];
    ops='{0,1,4,8,12,16,20,24,28};
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));
    req_valid=0;rsp_ready=0;req='0;clear=0;flush=0;
    device_word=0;expected_device=0;armed=0;fail_write=0;fail_address=0;
    reserved=0;reserved_addr=0;reserved_size=0;sequence_id=16'hfff0;
    checks=0;transactions=0;external_requests=0;mmio_writes=0;
    amo_count=0;sc_successes=0;sc_failures=0;error_count=0;
    repeat(4)@(negedge clk);rst_n=1;
    transact(MEM_WRITE,RAM,64'h1122334455667788,3,0);
    transact(MEM_WRITE,RAM+8,64'h8877665544332211,3,0);
    for(int b=0;b<8;b++)transact(MEM_WRITE,RAM+64'(b),64'(b+128),0,0);
    transact(MEM_READ,RAM,0,3,0);
    for(int size=2;size<=3;size++)for(int k=0;k<9;k++)begin
      transact(MEM_WRITE,RAM+16,64'h800000007fffffff,3,0);
      transact(MEM_AMO,RAM+16+(size==2?4:0),64'hffffffff80000001,size,ops[k]);
      transact(MEM_READ,RAM+16,0,3,0);
    end
    // Exact finite atomic cross: nine operations x three lane/width modes
    // (W low, W high, D) x five old-value classes x five operand classes x
    // observed hit/miss. Cache residency is established using transactions;
    // no internal cache state is assigned by the testbench.
    for(int k=0;k<9;k++)for(int lane=0;lane<3;lane++)
      for(int old_class=0;old_class<5;old_class++)for(int operand_class=0;operand_class<5;operand_class++)
        for(int miss_case=0;miss_case<2;miss_case++)begin
          logic [63:0] initial_word,operand,target,before_hits,before_misses;
          int access_size;
          access_size=lane==2?3:2;
          target=RAM+64'h4000+(lane==1?4:0);
          initial_word=64'ha5b6c7d8e9fa1021;
          operand=boundary_value(operand_class,lane!=2);
          if(lane==0)initial_word[31:0]=32'(boundary_value(old_class,1));
          else if(lane==1)initial_word[63:32]=32'(boundary_value(old_class,1));
          else initial_word=boundary_value(old_class,0);
          transact(MEM_WRITE,RAM+64'h4000,initial_word,3,0);
          // Four direct-mapped 16-byte lines make +64 a different tag at the
          // same index. Its read must evict the initialized line for miss cases.
          if(miss_case!=0)transact(MEM_READ,RAM+64'h4040,0,3,0);
          before_hits=hits;before_misses=misses;
          transact(MEM_AMO,target,operand,access_size,ops[k]);
          check(hits==before_hits+64'(miss_case==0)&&misses==before_misses+64'(miss_case!=0),
                "AMO residency is the requested observed hit/miss");
          // The ordinary byte-memory oracle checks old return data and all
          // selected/unselected bytes; this read observes the complete update.
          transact(MEM_READ,RAM+64'h4000,0,3,0);
          check(!amo_cross_seen[k][lane][old_class][operand_class][miss_case],"unique AMO cross cell");
          amo_cross_seen[k][lane][old_class][operand_class][miss_case]=1;amo_cross_cells++;
          $display("CPU05_AMO_CELL op=%0d lane=%0d old=%0d operand=%0d miss=%0d",k,lane,old_class,operand_class,miss_case);
        end
    foreach(amo_cross_seen[k,l,a,b,m])
      check(amo_cross_seen[k][l][a][b][m],"every declared AMO operand/residency cell checked");
    check(amo_cross_cells==1350,"AMO cross cardinality");
    transact(MEM_LR,RAM+32,0,3,0);transact(MEM_SC,RAM+32,91,3,0);
    transact(MEM_LR,RAM+32,0,3,0);transact(MEM_WRITE,RAM+40,92,3,0);transact(MEM_SC,RAM+32,93,3,0);
    transact(MEM_LR,RAM+32,0,2,0);transact(MEM_SC,RAM+36,93,2,0);
    transact(MEM_LR,RAM+36,0,2,0);transact(MEM_SC,RAM+36,94,2,0);
    transact(MEM_LR,RAM+32,0,3,0);
    @(negedge clk);clear=1;reserved=0;@(negedge clk);clear=0;
    transact(MEM_SC,RAM+32,95,3,0);
    flush_cache();
    foreach(model[a])check(memory.exists(a)!=0&&memory[a]==model[a],"flush writes every modified byte");
    transact(MEM_WRITE,RAM+256,64'habcddcba12345678,3,0);
    transact(MEM_WRITE,RAM+264,64'h87654321aabbccdd,3,0);
    @(negedge clk);armed=1;fail_write=1;fail_address=RAM+264;
    transact(MEM_READ,RAM+320,0,3,0,1);
    transact(MEM_READ,RAM+256,0,3,0);transact(MEM_READ,RAM+264,0,3,0);
    transact(MEM_READ,RAM+320,0,3,0);
    @(negedge clk);armed=1;fail_write=0;fail_address=RAM+392;
    transact(MEM_READ,RAM+384,0,3,0,1);
    transact(MEM_READ,RAM+320,0,3,0);transact(MEM_READ,RAM+384,0,3,0);
    transact(MEM_WRITE,RAM+448,64'hfeedfacedeadbeef,3,0);
    @(negedge clk);armed=1;fail_write=1;fail_address=RAM+448;
    flush_cache(1);
    transact(MEM_READ,RAM+448,0,3,0);flush_cache();
    foreach(model[a])check(memory.exists(a)!=0&&memory[a]==model[a],"retry preserves full dirty data");
    transact(MEM_WRITE,IO,1234,3,0);transact(MEM_READ,IO,0,3,0);
    transact(MEM_LR,IO,0,3,0,1);
    check(mmio_writes==1,"held MMIO response never duplicates a write");
    check(amo_count==1368&&sc_successes==2&&sc_failures==3&&error_count==3,"mandatory atomic/fault goals");
    check(hits>0&&misses>0&&writebacks>0,"cache mechanisms exercised");
    $display("CPU05_L2_PASS checks=%0d transactions=%0d amo=%0d amo_cross_cells=%0d sc_success=%0d sc_failure=%0d errors=%0d external_requests=%0d hits=%0d misses=%0d writebacks=%0d",checks,transactions,amo_count,amo_cross_cells,sc_successes,sc_failures,error_count,external_requests,hits,misses,writebacks);
    $finish;
  end
endmodule
