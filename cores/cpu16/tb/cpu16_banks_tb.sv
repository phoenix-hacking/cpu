`timescale 1ns/1ps
// Every geometry receives the same commands. Only the observation of bank
// pins and progress uses hierarchy. Expected data comes from an unbanked
// snapshot of the issued loads, indexed by architectural byte address.
module cpu16_bank_case #(parameter int LANES=1, BANKS=1)(
  input bit clk, output bit finished, output logic [63:0] digest
);
  import cpu16_pkg::*;
  typedef logic [63:0] word_t;
  localparam int ADD_VV=0, SUB_VV=1, XOR_VV=2, GATHER_VV=3, DOWN_VX=4;
  bit rst_n, offer, ready, valid, accept, req_valid, req_ready, rsp_valid, rsp_ready, stale;
  command_t cmd;
  request_t req;
  response_t rsp;
  completion_t done;
  word_t typ;
  logic [15:0] vl, vstart;
  cpu16_core #(.VLEN(256),.LANES(LANES),.WRITE_BANKS(BANKS)) dut (
    .clk_i(clk),.rst_ni(rst_n),.cmd_valid_i(offer),.cmd_ready_o(ready),.cmd_i(cmd),
    .done_valid_o(valid),.done_ready_i(accept),.done_o(done),.req_valid_o(req_valid),
    .req_ready_i(req_ready),.req_o(req),.rsp_valid_i(rsp_valid),.rsp_ready_o(rsp_ready),
    .rsp_i(rsp),.stale_o(stale),.vtype_o(typ),.vl_o(vl),.vstart_o(vstart)
  );
  word_t image[128], lhs[64], rhs[64], result[64], predicate, limit, offset;
  logic [63:0] active, written;
  int unsigned seed, rng;
  int size, bytes, capacity, length, start, vd, fn, pat, at, source[64];
  int trials, beats, splits, merged, writes, reads, holds, max_reads, max_blocked;
  int groups[4][5][4];
  bit drop_byte, row_error, skip_retry, bad_input, late;
  function automatic word_t sample_word();
    word_t r;
    for (int k=0;k<2;k++) begin
      rng^=rng<<13; rng^=rng>>17; rng^=rng<<5;
      r[32*k+:32]=rng;
    end
    return r;
  endfunction
  function automatic word_t value(int regno, index);
    return (image[4*regno+index*bytes/8] >> (8*((index*bytes)%8))) & limit;
  endfunction
  task automatic put(int regno, i, word_t data);
    for (int b=0;b<bytes;b++)
      image[4*regno+i*bytes/8][8*((i*bytes+b)%8)+:8]=data[8*b+:8];
  endtask
  task automatic issue(logic [31:0] insn, word_t rs1);
    if (!ready || valid || req_valid) $fatal(1,"CPU16_BANKS_ISSUE");
    cmd.tag++;
    cmd.pc=cmd.tag*4;
    cmd.insn=insn;
    cmd.rs1=rs1;
    offer=1;
    @(negedge clk);
    offer=0;
  endtask
  task automatic complete(int delay_cycles);
    completion_t saved;
    if (!valid || done.trap || done.epoch!=cmd.epoch || done.tag!=cmd.tag ||
        done.pc!=cmd.pc || done.fflags!=0) $fatal(1,"CPU16_BANKS_COMPLETION");
    saved=done;
    for (int k=0;k<=delay_cycles;k++) begin
      if (!valid || done!==saved || req_valid) $fatal(1,"CPU16_BANKS_UNSTABLE");
      for (int b=0;b<BANKS;b++) begin
        logic [7:0] observed;
        observed=dut.bank_mask[b];
        if (late && delay_cycles>0 && b==0) observed[0]=1;
        if (observed!=0) $fatal(1,"CPU16_BANKS_HELD_WRITE");
      end
      if (k<delay_cycles) begin
        holds++;
        @(negedge clk);
      end
    end
    accept=1;
    @(negedge clk);
    accept=0;
  endtask
  task automatic configure(int sz, n);
    issue({1'b0,11'(8*sz+1),5'd1,3'd7,5'd2,7'h57},64'(n));
    if (typ!=64'(sz*8+1) || vl!=16'(n) || done.scalar!=64'(n)) $fatal(1,"CPU16_BANKS_VL");
    complete(0);
  endtask
  // With m2/e64 exactly eight words cover a group, including all tails.
  task automatic transfer(bit store, int regno);
    issue({7'd1,5'd0,5'd1,3'd7,5'(regno),store ? 7'h27 : 7'h07},64'h1000);
    for (int j=0;j<8;j++) begin
      word_t data;
      request_t saved;
      data=image[regno*4+j];
      if (!req_valid || req.write!=store || req.size!=3 || req.addr!=64'h1000+8*64'(j)
          || req.id.element!=16'(j) || req.id.field!=0 || req.id.tag!=cmd.tag || req.id.epoch!=cmd.epoch)
        $fatal(1,"CPU16_BANKS_TRANSFER");
      if (store) begin
        if (req.data!==data) $fatal(1,"CPU16_BANKS_READBACK");
        digest=(digest^req.data)*64'h100000001b3;
      end
      saved=req;
      if (rng[j]) @(negedge clk);
      if (!req_valid || req!==saved) $fatal(1,"CPU16_BANKS_HOLD");
      req_ready=1;
      @(negedge clk);
      req_ready=0;
      if (bad_input && regno==8 && j==0) data^=1;
      rsp='{id:saved.id,data:data,default:'0};
      rsp_valid=1;
      @(posedge clk);
      if (!rsp_ready || stale) $fatal(1,"CPU16_BANKS_REPLY");
      @(negedge clk);
      rsp_valid=0;
    end
    complete(0);
  endtask

  task automatic plan(int variant);
    bytes=1<<size;
    capacity=64/bytes;
    limit='1>>(64-8*bytes);
    for (int block=0;block<4;block++) for (int j=0;j<8;j++) image[block*32+j]=sample_word();
    case (pat)
      0: predicate='1;
      1: predicate=0;
      2: predicate=64'haaaa_aaaa_aaaa_aaaa;
      default: predicate=sample_word();
    endcase
    image[0]=predicate;
    length=capacity;
    start=0;
    case (variant)
      0: ;
      1: length=0;
      2: length=1;
      3: start=1;
      4: start=capacity;
      5: length=capacity-1;
      default: begin
        length=1+int'(rng%(capacity));
        start=int'((rng>>8)%length);
      end
    endcase
    vd=24;
    if (fn==DOWN_VX && variant[0]) vd=8;
    if (fn<GATHER_VV) case (variant%3)
      1: vd=8;
      2: vd=16;
      default: ;
    endcase
    offset=64'(rng[31:16])%(64'(capacity)+2);
    if (fn==GATHER_VV)
      for (int i=0;i<capacity;i++) put(16,i,sample_word()%64'(capacity+2));
    active=0; written=0;
    for (int i=0;i<capacity;i++) begin
      rhs[i]=fn==DOWN_VX ? offset : value(16,i);
      source[i]=fn==GATHER_VV ? int'(rhs[i]) : fn==DOWN_VX ? i+int'(offset) : i;
      lhs[i]=source[i]<capacity ? value(8,source[i]) : 0;
      case (fn)
        ADD_VV: result[i]=(lhs[i]+rhs[i]) & limit;
        SUB_VV: result[i]=(lhs[i]-rhs[i]) & limit;
        XOR_VV: result[i]=lhs[i]^rhs[i];
        default: result[i]=lhs[i];
      endcase
      active[i]=predicate[i] && i>=start && i<length;
    end
  endtask

  // Determine the longest admissible prefix by counting distinct word
  // addresses per port. A second row in a bank is forbidden. A suffix
  // beyond the first conflict must have no effect on any write port.
  task automatic inspect_beat();
    bit [127:0] destinations, operands;
    int rows[BANKS], demand[BANKS], prefix, accepted, used, offered, observed_step;
    logic [7:0] byte_en[BANKS];
    word_t expected[BANKS];
    int row[BANKS];
    destinations=0; operands=0; accepted=0; used=0; offered=0;
    for (int b=0;b<BANKS;b++) begin
      rows[b]=0; demand[b]=0; byte_en[b]=0; expected[b]=0; row[b]=0;
    end
    if (at>=length || dut.index_q!=16'(at) || req_valid) $fatal(1,"CPU16_BANKS_INDEX");
    prefix=LANES;
    for (int p=0;p<LANES;p++) begin
      int i, w;
      i=at+p;
      if (i>=length || !active[i]) continue;
      offered++;
      if (dut.left[p]!==lhs[i] || dut.right[p]!==rhs[i]) $fatal(1,"CPU16_BANKS_OPERAND");
      if (source[i]<capacity) operands[32+source[i]*bytes/8]=1;
      if (fn!=DOWN_VX) operands[64+i*bytes/8]=1;
      w=vd*4+i*bytes/8;
      if (!destinations[w]) rows[w%BANKS]++;
      destinations[w]=1;
      if (rows[w%BANKS]>1 && p<prefix) prefix=p;
    end
    for (int w=0;w<128;w++) if (operands[w]) begin
      demand[w%BANKS]++;
      reads++;
      if (demand[w%BANKS]>max_reads) max_reads=demand[w%BANKS];
    end
    if (prefix<LANES) splits++;
    observed_step=skip_retry ? LANES : int'(dut.advance);
    if (observed_step!=prefix) $fatal(1,"CPU16_BANKS_RETRY");
    for (int i=at;i<at+prefix && i<length;i++) if (active[i]) begin
      int w, bank;
      if (written[i]) $fatal(1,"CPU16_BANKS_DUPLICATE");
      written[i]=1; accepted++;
      w=vd*4+i*bytes/8;
      bank=w%BANKS;
      if (byte_en[bank]==0) used++;
      else if (row[bank]!=w/BANKS) $fatal(1,"CPU16_BANKS_EXCLUSIVITY");
      row[bank]=w/BANKS;
      for (int j=0;j<bytes;j++) begin
        int lane;
        lane=(i*bytes+j)%8;
        if (byte_en[bank][lane]) $fatal(1,"CPU16_BANKS_COLLISION");
        byte_en[bank][lane]=1;
        expected[bank][8*lane+:8]=result[i][8*j+:8];
      end
      put(vd,i,result[i]);
    end
    for (int b=0;b<BANKS;b++) begin
      logic [7:0] seen;
      int target;
      seen=dut.bank_mask[b]; target=int'(dut.bank_row[b]);
      if (drop_byte && seen!=0) seen=seen & (seen-1'b1);
      if (row_error) target^=1;
      if (seen!==byte_en[b]) $fatal(1,"CPU16_BANKS_BYTES");
      if (seen!=0 && target!=row[b]) $fatal(1,"CPU16_BANKS_ROW");
      for (int j=0;j<8;j++) if (seen[j] && dut.bank_data[b][8*j+:8]!==expected[b][8*j+:8])
        $fatal(1,"CPU16_BANKS_PAYLOAD");
    end
    if (offered-accepted>max_blocked) max_blocked=offered-accepted;
    writes+=accepted; merged+=accepted-used;
    at+=prefix; beats++;
  endtask
  task automatic trial(int variant);
    logic [5:0] opcode;
    plan(variant);
    configure(3,8);
    for (int n=0;n<4;n++) transfer(0,8*n);
    configure(size,length);
    if (start!=0) begin
      issue({12'h008,5'd1,3'd1,5'd0,7'h73},64'(start));
      if (vstart!=16'(start)) $fatal(1,"CPU16_BANKS_START");
      complete(0);
    end
    case (fn)
      ADD_VV: opcode=0;
      SUB_VV: opcode=2;
      XOR_VV: opcode=11;
      GATHER_VV: opcode=12;
      default: opcode=15;
    endcase
    issue({opcode,pat==0,5'd8,5'd16,fn==DOWN_VX ? 3'd4 : 3'd0,5'(vd),7'h57},offset);
    at=start;
    while (!valid) begin
      inspect_beat();
      @(negedge clk);
      for (int w=0;w<128;w++) if (dut.vrf[w%BANKS][w/BANKS]!==image[w])
        $fatal(1,"CPU16_BANKS_IMAGE word=%0d",w);
    end
    if (written!==active || vstart!=0 || at<length) $fatal(1,"CPU16_BANKS_MISSING");
    complete(int'(rng[13:12]));
    configure(3,8);
    transfer(1,vd);
    groups[size][fn][pat]++;
    trials++;
  endtask
  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=42;
    rng=seed|32'h80000000;
    digest=64'hcbf29ce484222325;
    drop_byte=$test$plusargs("DROP_BYTE");
    row_error=$test$plusargs("BAD_ROW");
    skip_retry=$test$plusargs("SKIP_RETRY");
    bad_input=$test$plusargs("BAD_INPUT");
    late=$test$plusargs("LATE_WRITE");
    cmd='0; cmd.epoch=1;
    repeat (4) @(negedge clk);
    rst_n=1;
    @(negedge clk);
    for (int s=0;s<4;s++) for (int op=0;op<5;op++) for (int m=0;m<4;m++) begin
      size=s; fn=op; pat=m;
      for (int v=0;v<16;v++) trial(v);
      if (groups[s][op][m]!=16) $fatal(1,"CPU16_BANKS_CROSS");
    end
    if (writes==0 || reads==0 || holds==0 || trials!=1280 ||
        (LANES>1 && merged==0) || (LANES>BANKS && max_blocked!=LANES-BANKS) ||
        ((splits>0)!=(LANES>BANKS))) $fatal(1,"CPU16_BANKS_COUNTS");
    $display("CPU16_BANKS_CELL seed=%0d lanes=%0d banks=%0d groups=80 cases=%0d beats=%0d splits=%0d blocked=%0d merged=%0d reads=%0d peak=%0d writes=%0d holds=%0d digest=%h",
             seed,LANES,BANKS,trials,beats,splits,max_blocked,merged,reads,max_reads,writes,holds,digest);
    finished=1;
  end
endmodule

module cpu16_banks_tb;
  bit clk;
  always #5 clk=~clk;
  wire [8:0] finished;
  wire [63:0] digest[9];
  for (genvar l=0;l<3;l++) for (genvar b=0;b<3;b++)
    cpu16_bank_case #(.LANES(1<<l),.BANKS(1<<b)) test_case(clk,finished[3*l+b],digest[3*l+b]);
  initial begin
    wait (&finished);
    for (int i=1;i<9;i++) if (digest[i]!==digest[0]) $fatal(1,"CPU16_BANKS_GEOMETRY");
    $display("CPU16_BANKS_PASS configurations=9 digest=%h",digest[0]);
    $finish;
  end
  initial begin
    repeat (1000000) @(posedge clk);
    $fatal(1,"CPU16_BANKS_TIMEOUT");
  end
endmodule
