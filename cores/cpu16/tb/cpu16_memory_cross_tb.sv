`timescale 1ns/1ps
// Byte-level oracle for the local vector memory contract. The command
// issuer, address model and memory provider never inspect internal state.
module cpu16_memory_cross_tb;
  import cpu16_pkg::*;
  localparam int CONFIG=0, SEED_DATA=1, PREDICATE=2, INDICES=3, TEST=4, RESET_VL=5, DUMP=6;
  localparam int UNIT=0, FORWARD=1, BACKWARD=2, BROADCAST=3, OVER_FWD=4, OVER_REV=5,
                 UNORDERED=6, ORDERED=9, FIRST_FAULT=12;
  bit clk, rst_n, offer, ready, done_valid, accept_done, req_valid, accept_req;
  bit rsp_valid, rsp_ready, stale;
  always #5 clk=~clk;
  command_t cmd;
  completion_t done;
  request_t req;
  response_t rsp;
  logic [63:0] vtype;
  logic [15:0] vl, vstart;
  cpu16_core #(.VLEN(256),.LANES(4),.WRITE_BANKS(1)) dut (
    .clk_i(clk),.rst_ni(rst_n),.cmd_valid_i(offer),.cmd_ready_o(ready),.cmd_i(cmd),
    .done_valid_o(done_valid),.done_ready_i(accept_done),.done_o(done),
    .req_valid_o(req_valid),.req_ready_i(accept_req),.req_o(req),
    .rsp_valid_i(rsp_valid),.rsp_ready_o(rsp_ready),.rsp_i(rsp),
    .stale_o(stale),.vtype_o(vtype),.vl_o(vl),.vstart_o(vstart)
  );
  typedef logic [63:0] word_t;
  typedef logic [7:0] octet_t;
  octet_t ram[512], shadow[512];
  word_t dest[4][8], limit, digest;
  int nf, sew, bytes, shape, pattern, place, anchor, base_addr, stride, idx_size;
  int offsets[4], starts[4], order_i[32], order_f[32], total, inject_i, inject_f;
  int cases, faults, trims, controls, beats, ties, overlap, splits, pages;
  int unsigned seed, random_state;
  logic [3:0] mask;
  logic [511:0] hits;
  bit store, collision, indexed, ff, inject, wrong_tag, bad_ff, swapped;
  function automatic logic [2:0] width_code(int sz);
    return sz==0 ? 3'd0 : 3'(sz+4);
  endfunction
  function automatic word_t original(int i,f);
    return (64'h3174_d15c_53aa_0179 ^ (64'(8*i+f)*64'h1737_5b83_1de1_49db)) & limit;
  endfunction
  function automatic logic [31:0] instruction(bit wr, int regno, sz, fields, mode=0, aux=0, bit vm=1);
    return {3'(fields-1),1'b0,2'(mode),vm,5'(aux),5'd1,width_code(sz),5'(regno),wr ? 7'h27 : 7'h07};
  endfunction

  task automatic build_plan();
    int step, lo, hi;
    bit stop, alias_found;
    bytes=1<<sew;
    limit='1>>(64-8*bytes);
    ff=shape==FIRST_FAULT;
    indexed=shape>=UNORDERED && !ff;
    // Cycle the index EEW independently from the data EEW. With four
    // elements even an eight-bit offset reaches the largest tested slot.
    idx_size=(sew+place+pattern+int'(collision))%4;
    case (pattern)
      0: mask=4'hf; // vm=1
      1: mask=4'hb;
      2: mask=4'he; // index zero inactive
      default: mask=0;
    endcase
    inject=ff && mask[inject_i];
    case (place)
      0: anchor='h1840; // interior of a page
      1: anchor='h1a00; // line boundary
      default: anchor='h2000; // page boundary
    endcase
    step=bytes*nf;
    case (shape)
      FORWARD: stride=step+bytes;
      BACKWARD: stride=-(step+bytes);
      BROADCAST: stride=0;
      OVER_FWD: stride=bytes;
      OVER_REV: stride=-bytes;
      default: stride=step;
    endcase
    // For reverse accesses build ascending physical addresses and walk
    // backward from the last slot, independently of sign extension in RTL.
    lo=place==0 ? anchor+8 : anchor-bytes;
    base_addr=stride<0 ? lo+3*(-stride) : lo;
    for (int i=0;i<4;i++) begin
      case (shape)
        6,9: offsets[i]=((i+2)%4)*step; // nonmonotonic, disjoint
        7,10: offsets[i]=(i%3)*step;    // exact alias
        8,11: offsets[i]=((i+2)%4)*bytes; // partial segment overlap
        default: offsets[i]=0;
      endcase
      if (indexed) starts[i]=lo+offsets[i];
      else if (stride<0) starts[i]=lo+(3-i)*(-stride);
      else starts[i]=lo+i*stride;
      for (int f=0;f<nf;f++) dest[i][f]=original(i,f);
    end
    total=0; stop=0; alias_found=0; lo='h10000; hi=0;
    for (int i=0;i<4;i++) for (int f=0;f<nf;f++) if (mask[i] && !stop) begin
      int p;
      p=starts[i]+f*bytes;
      for (int j=0;j<total;j++)
        if (starts[order_i[j]]+order_f[j]*bytes==p) alias_found=1;
      if (p<lo) lo=p;
      if (p+bytes-1>hi) hi=p+bytes-1;
      order_i[total]=i; order_f[total]=f;
      total++;
      stop=inject && i==inject_i && f==inject_f;
    end
    if (alias_found) overlap++;
    if (total>0 && (lo>>6)!=(hi>>6)) splits++;
    if (total>0 && (lo>>12)!=(hi>>12)) pages++;
    if (total>0 && hi-lo>=480) $fatal(1,"CPU16_MEMORY_WINDOW");
    for (int b=0;b<512;b++) begin
      ram[b]=8'(b*137+cases*31);
      shadow[b]=ram[b];
    end
  endtask

  // The oracle addresses the shadow using the planned element and field.
  // The provider addresses RAM with the actual request pins. A peer changes
  // one byte of this field or a disjoint byte during request backpressure.
  task automatic transfer(int phase, n);
    int i, f, p, sz, peer_address, b0;
    bit wr, fail;
    word_t data, expected;
    request_t saved;
    data=0; expected=0; fail=0;
    wr=phase==DUMP || (phase==TEST && store);
    sz=sew;
    i=n/nf; f=n%nf; p=int'(cmd.rs1)+n*bytes;
    case (phase)
      SEED_DATA: data=original(i,f);
      PREDICATE: begin i=0; f=0; sz=0; data=64'(mask); end
      INDICES: begin
        i=n; f=0; sz=idx_size; p=int'(cmd.rs1)+(i<<sz); data=64'(offsets[i]);
      end
      TEST: begin
        i=order_i[n]; f=order_f[n]; p=starts[i]+f*bytes;
        fail=inject && i==inject_i && f==inject_f;
      end
      DUMP: expected=dest[i][f];
      default: $fatal(1,"CPU16_MEMORY_SPURIOUS");
    endcase
    if (req.id.tag!=cmd.tag || req.id.epoch!=cmd.epoch || req.id.element!=16'(i) ||
        req.id.field!=3'(f) || req.addr!==64'(p) || req.size!=2'(sz) || req.write!=wr)
      $fatal(1,"CPU16_MEMORY_ID shape=%0d phase=%0d i=%0d f=%0d addr=%h wanted=%h",shape,phase,i,f,req.addr,p);
    saved=req;
    if (phase==TEST) begin
      b0=int'(random_state[2:0])%bytes;
      peer_address=collision ? p+b0 : anchor-32;
      ram[peer_address%512]^=8'had;
      shadow[peer_address%512]^=8'had;
      if (collision) ties++;
      beats++;
      repeat (1+int'(random_state[3])) @(negedge clk);
      if (!req_valid || req!==saved) $fatal(1,"CPU16_MEMORY_HOLD");
      for (int b=0;b<bytes;b++) begin
        data[8*b+:8]=ram[(int'(req.addr)+b)%512];
        expected[8*b+:8]=shadow[(p+b)%512];
      end
      if (data!==expected) $fatal(1,"CPU16_MEMORY_PEER_READ");
      if (!store && !fail) dest[i][f]=expected;
      if (store) expected=original(i,f);
    end
    if (wr && req.data!==expected) $fatal(1,"CPU16_MEMORY_DATA phase=%0d i=%0d f=%0d data=%h expected=%h",
                                        phase,i,f,req.data,expected);
    accept_req=1;
    @(negedge clk);
    accept_req=0;
    if (phase==TEST && store) begin
      for (int b=0;b<bytes;b++) begin
        ram[(int'(saved.addr)+b)%512]=saved.data[8*b+:8];
        shadow[(p+b)%512]=expected[8*b+:8];
      end
      if (swapped) ram[p%512]^=1;
      for (int b=0;b<bytes;b++) if (ram[(p+b)%512]!==shadow[(p+b)%512])
        $fatal(1,"CPU16_MEMORY_PEER_STORE");
    end
    if (phase==DUMP) digest=(digest^saved.data)*64'h100000001b3;
    rsp='{id:saved.id,data:data,fault:fail,cause:6'd5};
    // A wrong field must drain without consuming the live transfer.
    if (phase==TEST && random_state[5:4]==1) begin
      rsp.id.field=saved.id.field^3'd1;
      rsp.fault=1;
      rsp_valid=1;
      @(posedge clk);
      if (!rsp_ready || !stale) $fatal(1,"CPU16_MEMORY_STALE");
      @(negedge clk);
      rsp.id=saved.id; rsp.fault=fail;
    end
    if (phase==TEST && wrong_tag) rsp.id.tag^=1;
    if (phase==TEST && fail && bad_ff) rsp.fault=0;
    rsp_valid=1;
    @(posedge clk);
    if (!rsp_ready || stale) $fatal(1,"CPU16_MEMORY_REPLY");
    @(negedge clk);
    rsp_valid=0;
    random_state={random_state[30:0],random_state[31]^random_state[21]^random_state[1]^random_state[0]};
  endtask

  task automatic issue(int phase);
    int n, count, mode, aux, expected_vl;
    bit trap;
    completion_t held;
    if (!ready) $fatal(1,"CPU16_MEMORY_READY");
    cmd.tag++;
    cmd.pc=cmd.tag*4;
    cmd.rs1=64'h4000;
    cmd.rs2=0;
    count=0;
    expected_vl=4;
    trap=0;
    case (phase)
      CONFIG,RESET_VL: cmd.insn={2'b11,10'(sew<<3),5'd4,3'd7,5'd1,7'h57};
      SEED_DATA,DUMP: begin
        cmd.insn=instruction(phase==DUMP,8,sew,nf);
        count=4*nf;
      end
      PREDICATE: begin
        cmd.insn=instruction(0,0,0,1,0,11); count=1;
      end
      INDICES: begin
        cmd.insn=instruction(0,24,idx_size,1); count=4;
      end
      TEST: begin
        cmd.rs1=64'(base_addr);
        cmd.rs2=64'($signed(stride));
        mode=indexed ? (shape>=ORDERED ? 3 : 1) : (shape==UNIT || ff ? 0 : 2);
        aux=indexed ? 24 : ff ? 16 : mode==2 ? 2 : 0;
        cmd.insn=instruction(store,8,indexed ? idx_size : sew,nf,mode,aux,pattern==0);
        count=total;
        trap=inject && inject_i==0;
        if (inject && !trap) expected_vl=inject_i;
      end
      default: $fatal(1,"CPU16_MEMORY_PHASE");
    endcase
    offer=1;
    @(negedge clk);
    offer=0;
    n=0;
    while (!done_valid) begin
      if (req_valid) begin
        if (n>=count) $fatal(1,"CPU16_MEMORY_EXCESS phase=%0d shape=%0d",phase,shape);
        transfer(phase,n);
        n++;
      end else @(negedge clk);
    end
    if (n!=count || done.trap!=trap || done.tag!=cmd.tag || done.epoch!=cmd.epoch ||
        done.pc!=cmd.pc || done.fflags!=0 || vtype!=64'(sew*8) || vl!=16'(expected_vl) ||
        vstart!=0 || (trap && (done.cause!=5 || done.tval!=64'(starts[0]+bytes*inject_f))))
      $fatal(1,"CPU16_MEMORY_COMPLETION phase=%0d shape=%0d got=%0d expected=%0d trap=%b vl=%0d",
             phase,shape,n,count,done.trap,vl);
    held=done;
    if (phase==TEST) begin
      repeat (1+int'(random_state[7])) @(negedge clk);
      if (!done_valid || done!==held || req_valid) $fatal(1,"CPU16_MEMORY_DONE_HOLD");
    end
    accept_done=1;
    @(negedge clk);
    accept_done=0;
  endtask

  task automatic trial(int slot);
    build_plan();
    for (int phase=0;phase<=DUMP;phase++) begin
      if ((phase==INDICES && !indexed) || (phase==PREDICATE && pattern==0) ||
          (phase==RESET_VL && !ff)) continue;
      issue(phase);
    end
    for (int b=0;b<512;b++) if (ram[b]!==shadow[b]) $fatal(1,"CPU16_MEMORY_IMAGE");
    if (ff) begin
      if (!inject) controls++;
      else if (inject_i==0) faults++;
      else trims++;
    end
    if (hits[slot]) $fatal(1,"CPU16_MEMORY_DUPLICATE");
    hits[slot]=1;
    cases++;
  endtask

  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=42;
    random_state=seed|32'h8000_0000;
    wrong_tag=$test$plusargs("WRONG_TAG");
    bad_ff=$test$plusargs("IGNORE_FF");
    swapped=$test$plusargs("CORRUPT_BYTE");
    digest=64'hcbf2_9ce4_8422_2325;
    cmd='0; cmd.epoch=1;
    repeat (4) @(negedge clk);
    rst_n=1;
    @(negedge clk);
    for (int s=0;s<4;s++) for (int fields=1;fields<=8;fields++) begin
      sew=s; nf=fields;
      for (int k=0;k<=FIRST_FAULT;k++) begin
        if (nf==1 && (k inside {OVER_FWD,OVER_REV,8,11})) continue;
        shape=k; hits=0;
        for (int p=0;p<3;p++) for (int m=0;m<4;m++) for (int c=0;c<2;c++) begin
          place=p; pattern=m; collision=c[0];
          if (k==FIRST_FAULT) begin
            // Faults can target any field, including an inactive element.
            if (p==0) continue;
            store=0;
            for (int i=0;i<4;i++) for (int f=0;f<nf;f++) begin
              inject_i=i; inject_f=f;
              trial(((((p-1)*4+m)*2+c)*4+i)*nf+f);
            end
          end else begin
            inject_i=0; inject_f=0;
            for (int w=0;w<2;w++) begin
              store=w[0];
              trial(((p*4+m)*2+c)*2+w);
            end
          end
        end
        $display("CPU16_CROSS_CELL sew=%0d fields=%0d shape=%0d hits=%h",8<<sew,nf,k,hits);
        $fflush();
      end
    end
    $display("CPU16_CROSS_PASS seed=%0d cases=%0d beats=%0d collisions=%0d overlap=%0d line=%0d page=%0d traps=%0d trims=%0d suppressed=%0d digest=%h",
             seed,cases,beats,ties,overlap,splits,pages,faults,trims,controls,digest);
    $finish;
  end
  initial begin
    repeat (12000000) @(posedge clk);
    $fatal(1,"CPU16_MEMORY_TIMEOUT");
  end
endmodule
