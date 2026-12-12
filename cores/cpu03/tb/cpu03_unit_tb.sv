`timescale 1ns/1ps
// Exhaustive compressed decode plus independent arithmetic and byte-memory tests.
/* verilator lint_off SYNCASYNCNET */
module cpu03_unit_tb;
  import cpu01_pkg::*;
  import cpu03_ref_pkg::*;
  logic clk;
  initial begin clk=0; forever #5 clk=~clk; end
  logic rst_n=0;
  logic [15:0] c;
  logic [31:0] expanded;
  logic illegal;
  rv32c_decode c_dut(.insn_i(c),.insn_o(expanded),.illegal_o(illegal));
  logic m_valid=0,m_ready,m_rsp,m_rsp_ready=0,m_abort=0,m_busy;
  logic [2:0] m_op=0;
  logic [31:0] lhs=0,rhs=0,m_result;
  rv32m_iterative m_dut(.clk_i(clk),.rst_ni(rst_n),.abort_i(m_abort),.req_valid_i(m_valid),
    .req_ready_o(m_ready),.op_i(m_op),.lhs_i(lhs),.rhs_i(rhs),.rsp_valid_o(m_rsp),
    .rsp_ready_i(m_rsp_ready),.result_o(m_result),.busy_o(m_busy));
  logic qvalid=0,qready,qwrite=0,qcache=1,rvalid,rready=0,rerror;
  logic [31:0] qaddr=0,qdata=0,rdata;
  logic [3:0] qmask=0;
  logic flush_valid=0,flush_ready,flush_rsp,flush_error,flush_rsp_ready=0;
  logic [31:0] flush_error_addr;
  logic bvalid,bready,bwrite,svalid,sready,serror;
  logic [31:0] baddr,bdata,sdata;
  logic [3:0] bmask;
  // This unit checks transaction phases; the core/UVM benches check all counters.
  /* verilator lint_off UNUSEDSIGNAL */
  cpu03_pkg::cache_debug_t cache_debug;
  /* verilator lint_on UNUSEDSIGNAL */
  cpu03_cache #(.LINES(4)) cache_dut(.clk_i(clk),.rst_ni(rst_n),
    .req_valid_i(qvalid),.req_ready_o(qready),.req_addr_i(qaddr),.req_write_i(qwrite),
    .req_wdata_i(qdata),.req_wstrb_i(qmask),.req_cacheable_i(qcache),
    .rsp_valid_o(rvalid),.rsp_ready_i(rready),.rsp_rdata_o(rdata),.rsp_error_o(rerror),
    .maint_valid_i(flush_valid),.maint_ready_o(flush_ready),.maint_invalidate_i(1'b1),
    .maint_rsp_valid_o(flush_rsp),.maint_rsp_ready_i(flush_rsp_ready),
    .maint_rsp_error_o(flush_error),.maint_error_addr_o(flush_error_addr),
    .bus_req_valid_o(bvalid),.bus_req_ready_i(bready),.bus_req_addr_o(baddr),
    .bus_req_write_o(bwrite),.bus_req_wdata_o(bdata),.bus_req_wstrb_o(bmask),
    .bus_rsp_valid_i(svalid),.bus_rsp_ready_o(sready),.bus_rsp_rdata_i(sdata),
    .bus_rsp_error_i(serror),.debug_o(cache_debug));
  byte unsigned backing[8192];
  bit pending,pwrite;
  logic [31:0] paddr,pdata;
  logic [3:0] pmask;
  int delay_count,cycles,bus_reads,bus_writes;
  bit inject_error=0,error_write=0;
  logic [31:0] error_addr=0;
  int compressed_cases=0,legal_cases=0,m_cases=0,m_aborts=0,cache_cases=0,reset_cases=0;
  int family_hits[26];
  // Counts are earned only after comparison with the independent ISA model.
  // MUL's high-half classification uses signed extension of both operands;
  // its architecturally returned low half is independent of that convention.
  int mul_cells[4][2][2][2];
  int div_cells[4][3][2];
  cpu03_reference model;
  assign bready=rst_n && !pending && !svalid && cycles%5!=1;
  function automatic logic [31:0] word_at(input int unsigned a);
    return {backing[a+3],backing[a+2],backing[a+1],backing[a]};
  endfunction
  function automatic string trap_name(input logic [31:0] cause);
    case(cause)
      CAUSE_INSN_MISALIGNED:return "instruction alignment";
      CAUSE_INSN_ACCESS:return "instruction access";
      CAUSE_ILLEGAL:return "illegal instruction";
      CAUSE_BREAKPOINT:return "breakpoint";
      CAUSE_LOAD_MISALIGNED:return "load alignment";
      CAUSE_LOAD_ACCESS:return "load access";
      CAUSE_STORE_MISALIGNED:return "store alignment";
      CAUSE_STORE_ACCESS:return "store access";
      CAUSE_ECALL:return "environment call";
      default:return "unknown";
    endcase
  endfunction
  task automatic put_word(input int unsigned a,input logic [31:0] v);
    for(int b=0;b<4;b++) backing[a+b]=v[8*b+:8];
  endtask
  always @(posedge clk) begin
    if(!rst_n) begin pending<=0;svalid<=0;serror<=0;delay_count<=0;cycles<=0;end
    else begin
      cycles<=cycles+1;
      if(svalid && sready) svalid<=0;
      if(pending) begin
        if(delay_count!=0) delay_count<=delay_count-1;
        else begin
          pending<=0;svalid<=1;
          serror<=inject_error && paddr==error_addr && pwrite==error_write;
          sdata<=word_at(int'(paddr));
          if(pwrite && !(inject_error && paddr==error_addr && error_write))
            for(int b=0;b<4;b++) if(pmask[b]) backing[int'(paddr)+b]<=pdata[8*b+:8];
        end
      end
      if(bvalid && bready) begin
        if(pending || svalid) $fatal(1,"UNIT_BUS double owner");
        if(baddr[1:0]!=0 || baddr>8188) $fatal(1,"UNIT_BUS address %h",baddr);
        pending<=1;paddr<=baddr;pdata<=bdata;pmask<=bmask;pwrite<=bwrite;
        delay_count<=2+cycles%4;
        if(bwrite) bus_writes<=bus_writes+1;else bus_reads<=bus_reads+1;
      end
    end
  end
  task automatic reset_all;
    @(negedge clk);rst_n=0;qvalid=0;rready=0;flush_valid=0;flush_rsp_ready=0;
    m_valid=0;m_rsp_ready=0;m_abort=0;
    repeat(3) @(negedge clk);
    rst_n=1;@(negedge clk);
  endtask
  task automatic check_m(input logic [2:0] op,input logic [31:0] a,b);
    /* verilator lint_off UNUSEDSIGNAL */
    cpu01_retire_t expected;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [31:0] saved;
    logic signed [63:0] signed_a,signed_b;
    logic [63:0] product;
    bit [1:0] exception_class;
    model.reset_state();model.regs[1]=a;model.regs[2]=b;
    model.put_word(0,{7'b0000001,5'd2,5'd1,op,5'd3,7'b0110011});
    expected=model.step();
    if(expected.trap) $fatal(1,"UNIT_M reference unexpectedly trapped: %s",trap_name(expected.cause));
    @(negedge clk);m_valid=1;m_op=op;lhs=a;rhs=b;
    do @(posedge clk);while(!m_ready);
    @(negedge clk);m_valid=0;
    wait(m_rsp);#1;
    if(m_result!==expected.rd_wdata) $fatal(1,"UNIT_M op%0d a%h b%h got%h expected%h",op,a,b,m_result,expected.rd_wdata);
    if(op<4) begin
      signed_a={{32{a[31]}},a};signed_b={{32{b[31]}},b};
      case(op)
        0,1:product=64'(signed_a*signed_b);
        2:product=64'(signed_a*$signed({32'b0,b}));
        default:product={32'b0,a}*{32'b0,b};
      endcase
      if(op==0 && m_result!==product[31:0]) $fatal(1,"CPU03_MUL_LOW_HALF");
      mul_cells[int'(op)][int'(a[31])][int'(b[31])][product[63:32]!=0]++;
    end else begin
      exception_class=b==0 ? 0 : ((op==4 || op==6) && a==32'h80000000 && b==32'hffffffff ? 1 : 2);
      div_cells[int'(op)-4][exception_class][int'(expected.rd_wdata[31])]++;
    end
    saved=m_result;
    repeat(3) begin @(negedge clk);if(!m_rsp || m_result!==saved || m_ready) $fatal(1,"UNIT_M held result");end
    m_rsp_ready=1;@(negedge clk);m_rsp_ready=0;
    if(m_rsp || !m_ready) $fatal(1,"UNIT_M consume");
    m_cases++;
  endtask
  task automatic report_arithmetic_cells;
    bit reachable;
    int observed;
    observed=0;
    for(int op=0;op<4;op++)for(int a=0;a<2;a++)for(int b=0;b<2;b++)for(int high=0;high<2;high++)begin
      // Negative signed times a high-bit-set unsigned operand, and two
      // high-bit-set unsigned operands, cannot have an all-zero high half.
      reachable=!(op>=2 && a==1 && b==1 && high==0);
      if(reachable && mul_cells[op][a][b][high]==0) $fatal(1,"CPU03_MUL_CROSS_MISSING op=%0d lhs_sign=%0d rhs_sign=%0d high_nonzero=%0d",op,a,b,high);
      if(!reachable && mul_cells[op][a][b][high]!=0) $fatal(1,"CPU03_MUL_CROSS_ILLEGAL");
      if(reachable)begin
        $display("CPU03_ARITH_CELL kind=mul op=%0d lhs_sign=%0d rhs_sign=%0d high_nonzero=%0d hits=%0d",op,a,b,high,mul_cells[op][a][b][high]);
        observed++;
      end
    end
    for(int op=4;op<8;op++)for(int exceptional=0;exceptional<3;exceptional++)for(int signbit=0;signbit<2;signbit++)begin
      reachable=exceptional==2 ||
        (exceptional==0 && (op>=6 || signbit==1)) ||
        (exceptional==1 && ((op==4 && signbit==1) || (op==6 && signbit==0)));
      if(reachable && div_cells[op-4][exceptional][signbit]==0) $fatal(1,"CPU03_DIV_CROSS_MISSING op=%0d exception=%0d result_msb=%0d",op,exceptional,signbit);
      if(!reachable && div_cells[op-4][exceptional][signbit]!=0) $fatal(1,"CPU03_DIV_CROSS_ILLEGAL");
      if(reachable)begin
        $display("CPU03_ARITH_CELL kind=div op=%0d exception=%0d result_msb=%0d hits=%0d",op,exceptional,signbit,div_cells[op-4][exceptional][signbit]);
        observed++;
      end
    end
    if(observed!=46) $fatal(1,"CPU03_ARITH_CELLS expected=46 observed=%0d",observed);
    $display("CPU03_ARITH_MATRIX PASS cells=%0d",observed);
  endtask
  task automatic demand(input bit wr,input logic [31:0] addr,value,input logic [3:0] mask,
      input bit cached,expect_error,input logic [31:0] expected);
    @(negedge clk);qvalid=1;qaddr=addr;qwrite=wr;qdata=value;qmask=mask;qcache=cached;
    do @(posedge clk);while(!qready);
    @(negedge clk);qvalid=0;
    wait(rvalid);#1;
    if(rerror!=expect_error || (!wr && !rerror && rdata!==expected))
      $fatal(1,"UNIT_CACHE addr%h err%0b expectederr%0b got%h expected%h",addr,rerror,expect_error,rdata,expected);
    repeat(2) @(negedge clk);
    rready=1;@(negedge clk);rready=0;
    cache_cases++;
  endtask
  task automatic flush_cache(input bit expected_error,input logic [31:0] expected_addr);
    @(negedge clk);flush_valid=1;
    do @(posedge clk);while(!flush_ready);
    @(negedge clk);flush_valid=0;
    wait(flush_rsp);#1;
    if(flush_error!=expected_error || (flush_error && flush_error_addr!=expected_addr))
      $fatal(1,"UNIT_FLUSH error%0d addr%h",flush_error,flush_error_addr);
    @(negedge clk);flush_rsp_ready=1;@(negedge clk);flush_rsp_ready=0;
    cache_cases++;
  endtask
  initial begin
    logic [31:0] expected,values[12];
    bit legal;
    int family,before_reads,before_writes;
    pending=0;svalid=0;serror=0;sdata=0;cycles=0;bus_reads=0;bus_writes=0;
    model=new();c=0;
    foreach(backing[i]) backing[i]=8'(i ^ (i>>8));
    foreach(family_hits[i]) family_hits[i]=0;
    // This is all compressed encodings, including reserved and hint space.
    for(int n=0;n<65536;n++) if((n&3)!=3) begin
      c=16'(n);expected=ref_expand16(c,legal,family);#1;
      if(illegal==legal || (legal && expanded!==expected))
        $fatal(1,"UNIT_C c%h illegal%0b legal%0b got%h expected%h",c,illegal,legal,expanded,expected);
      compressed_cases++;
      if(legal) begin
        if(family<0 || family>=26) $fatal(1,"UNIT_C invalid reference family %0d",family);
        legal_cases++;family_hits[family]++;
      end
    end
    foreach(family_hits[i]) if(family_hits[i]==0) $fatal(1,"UNIT_C family%0d empty",i);
    $display("CPU03_UNIT_C PASS patterns=%0d legal=%0d families=26",compressed_cases,legal_cases);
    reset_all();
    values='{32'b0,32'd1,32'd2,32'd3,32'h7fffffff,32'h80000000,
      32'hffffffff,32'hfffffffe,32'h55555555,32'haaaaaaaa,32'h00010000,32'hffff0000};
    for(int op=0;op<8;op++) begin
      foreach(values[a]) foreach(values[b]) check_m(3'(op),values[a],values[b]);
      repeat(32) check_m(3'(op),$urandom,$urandom);
      for(int age=0;age<5;age++) begin
        @(negedge clk);m_valid=1;m_op=3'(op);lhs=32'h81234567;rhs=32'h01234567;
        do @(posedge clk);while(!m_ready);
        @(negedge clk);m_valid=0;
        // Last age aborts a completed result held under output backpressure.
        repeat(age==4 ? 34 : (age==3 ? 31 : age*7)) @(negedge clk);
        m_abort=1;@(negedge clk);m_abort=0;#1;
        if(m_rsp || m_busy || !m_ready) $fatal(1,"UNIT_M abort age%0d",age);
        check_m(3'(op),32'hfffffff9,32'd3);m_aborts++;
      end
    end
    // Cold reset while busy, then reuse with different operands.
    for(int op=0;op<8;op++) begin
      @(negedge clk);m_valid=1;m_op=3'(op);lhs=32'hffffffff;rhs=123;
      do @(posedge clk);while(!m_ready);
      @(negedge clk);m_valid=0;repeat(11) @(negedge clk);reset_all();
      check_m(3'(op),32'd12345,32'd7);reset_cases++;
    end
    $display("CPU03_UNIT_M PASS operations=%0d aborts=%0d resets=%0d",m_cases,m_aborts,reset_cases);
    report_arithmetic_cells();
    reset_all();
    demand(0,32'h100,0,0,1,0,word_at('h100));
    demand(1,32'h104,32'h55aa77cc,4'b0101,1,0,0);
    expected=word_at('h104);expected[7:0]=8'hcc;expected[23:16]=8'haa;
    demand(0,32'h104,0,0,1,0,expected);
    before_writes=bus_writes;
    demand(0,32'h140,0,0,1,0,word_at('h140));
    if(bus_writes-before_writes!=4 || word_at('h104)!=expected) $fatal(1,"UNIT_CACHE dirty victim identity/mask");
    demand(0,32'h104,0,0,1,0,expected);
    before_reads=bus_reads;before_writes=bus_writes;
    demand(0,32'h180,0,0,0,0,word_at('h180));
    demand(1,32'h180,32'habcd1234,4'b1010,0,0,0);
    if(bus_reads-before_reads!=1 || bus_writes-before_writes!=1) $fatal(1,"UNIT_CACHE uncached duplicated");
    for(int beat=0;beat<4;beat++) begin
      reset_all();inject_error=1;error_write=0;error_addr=32'h200+32'(4*beat);
      demand(0,32'h200,0,0,1,1,0);
      inject_error=0;before_reads=bus_reads;
      demand(0,32'h200,0,0,1,0,word_at('h200));
      if(bus_reads-before_reads!=4) $fatal(1,"UNIT_CACHE partial refill installed beat%0d",beat);
    end
    for(int beat=0;beat<4;beat++) begin
      reset_all();demand(1,32'h300,32'hcafef00d,4'hf,1,0,0);
      inject_error=1;error_write=1;error_addr=32'h300+32'(4*beat);
      demand(0,32'h340,0,0,1,1,0);
      demand(0,32'h300,0,0,1,0,32'hcafef00d);
      inject_error=0;before_writes=bus_writes;
      demand(0,32'h340,0,0,1,0,word_at('h340));
      if(bus_writes-before_writes!=4 || word_at('h300)!=32'hcafef00d) $fatal(1,"UNIT_CACHE dirty retry beat%0d",beat);
    end
    reset_all();demand(1,32'h400,32'h87654321,4'hf,1,0,0);
    inject_error=1;error_write=0;error_addr=32'h448;
    demand(0,32'h440,0,0,1,1,0);inject_error=0;
    demand(0,32'h400,0,0,1,0,32'h87654321);
    if(word_at('h400)!=32'h87654321) $fatal(1,"UNIT_CACHE writeback before failed refill");
    demand(1,32'h500,32'hfedcba98,4'hf,1,0,0);
    inject_error=1;error_write=1;error_addr=32'h508;
    flush_cache(1,32'h508);demand(0,32'h500,0,0,1,0,32'hfedcba98);
    inject_error=0;flush_cache(0,0);put_word('h500,32'h11223344);
    demand(0,32'h500,0,0,1,0,32'h11223344);
    // Reset at each active refill beat; old endpoint work is canceled jointly.
    for(int beat=0;beat<4;beat++) begin
      reset_all();@(negedge clk);qvalid=1;qwrite=0;qaddr=32'h600;qcache=1;qmask=0;
      do @(posedge clk);while(!qready);
      @(negedge clk);qvalid=0;
      wait(cache_debug.refill && cache_debug.beat==2'(beat) && pending);
      reset_all();put_word('h600,32'h90000000+32'(beat));
      demand(0,32'h600,0,0,1,0,32'h90000000+32'(beat));reset_cases++;
    end
    for(int beat=0;beat<4;beat++) begin
      reset_all();demand(1,32'h700,32'hbeef1234,4'hf,1,0,0);
      @(negedge clk);qvalid=1;qwrite=0;qaddr=32'h740;qcache=1;qmask=0;
      do @(posedge clk);while(!qready);
      @(negedge clk);qvalid=0;
      wait(cache_debug.writeback && cache_debug.beat==2'(beat) && pending);
      reset_all();put_word('h700,32'ha0000000+32'(beat));
      demand(0,32'h700,0,0,1,0,32'ha0000000+32'(beat));reset_cases++;
    end
    $display("CPU03_UNIT_CACHE PASS transactions=%0d reset_phases=%0d bus_reads=%0d bus_writes=%0d",cache_cases,reset_cases-8,bus_reads,bus_writes);
    $display("CPU03_UNIT PASS compressed=%0d arithmetic=%0d aborts=%0d resets=%0d cache_transactions=%0d",compressed_cases,m_cases,m_aborts,reset_cases,cache_cases);
    $finish;
  end
  initial begin #100000000;$fatal(1,"CPU03_UNIT timeout");end
endmodule
/* verilator lint_on SYNCASYNCNET */
