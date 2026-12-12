`timescale 1ns/1ps
// Observe transfers and retirement through the same CPU16 interface used
// by software. Hierarchical monitors additionally audit physical ownership.
module cpu16_window_tb #(parameter int LANES=4, BANKS=1, parameter bit USE_UVM=0);
  import cpu16_pkg::*;
  typedef logic [63:0] word_t;
  bit finished;
  bit clk, rst_n, send, ready, chain, valid, accept, request, take, respond, ack, stale;
  bit resolve, allowed, canceled;
  bit [1:0] reason;
  bit [31:0] epoch;
  word_t tag;
  bit [BANKS-1:0] rr, wr;
  command_t cmd, child, leaf;
  request_t req;
  response_t rsp;
  completion_t done;
  word_t typ;
  logic [15:0] vl, start;
  cpu16_window #(.LANES(LANES),.BANKS(BANKS)) dut(
    .clk_i(clk),.rst_ni(rst_n),.cmd_valid_i(send),.cmd_ready_o(ready),.cmd_i(cmd),
    .chain_i(chain),.child_i(child),.leaf_i(leaf),.resolve_valid_i(resolve),.resolve_ready_o(allowed),
    .resolve_epoch_i(epoch),.resolve_tag_i(tag),.resolve_kind_i(reason),.canceled_o(canceled),
    .read_ready_i(rr),.write_ready_i(wr),.done_valid_o(valid),.done_ready_i(accept),
    .done_o(done),.req_valid_o(request),.req_ready_i(take),.req_o(req),
    .rsp_valid_i(respond),.rsp_ready_o(ack),.rsp_i(rsp),.stale_o(stale),
    .vtype_o(typ),.vl_o(vl),.vstart_o(start)
  );
  always #5 clk = !clk;
  int unsigned seed, rng, timing;
  int cycles, trials, stalls, work, approvals, squashes, drains, resets, stale_count;
  int size, fn, pressure, src_a, src_b, n, parent_beats, child_beats;
  int conflicts[3][4][2][2][3];
  int ancestry[3][3][2];
  bit tracking, speculative, approved, revoked, scalar, exceptional;
  bit [31:0] seen[4];
  bit [63:0] committed;
  word_t image[128], mirror[128], expectation[32], digest;
  word_t consumer[8];
  int kernels, leaf_beats;
  word_t leaf_expected;
  function automatic int unsigned random_data();
    rng ^= rng<<13; rng ^= rng>>17; rng ^= rng<<5;
    return rng;
  endfunction
  function automatic word_t fetch(int r, idx, sz);
    int bits;
    bits = 8 << sz;
    return (mirror[4*r+idx*bits/64] >> (idx*bits%64)) & (64'hffff_ffff_ffff_ffff >> (64-bits));
  endfunction
  task automatic replace_element(int r, idx, sz, word_t value);
    for (int b=0; b<(1<<sz); b++) begin
      int off;
      off = (idx<<sz)+b;
      image[4*r+off/8][8*(off%8)+:8] = value[b*8+:8];
    end
  endtask
  // The oracle uses mathematical signed values at the source precision.
  function automatic word_t calculate(int idx);
    longint a,b,modulus;
    modulus = 64'd1 << (8<<size);
    a = fetch(src_a,idx,size);
    b = fetch(src_b,idx,size);
    if (fn%2 == 1) begin
      if (a >= modulus/2) a -= modulus;
      if (b >= modulus/2) b -= modulus;
    end
    return (fn<2 ? a+b : a-b) & (64'hffff_ffff_ffff_ffff >> (64-(16<<size)));
  endfunction

  always @(posedge clk) begin : observe
    cycles++;
    if (cycles>2000000) $fatal(1,"WINDOW_WATCHDOG");
    if (rst_n && tracking) begin
      if (request) $fatal(1,"WINDOW_EXTERNAL");
      if (respond) begin
        if (!ack || !stale) $fatal(1,"WINDOW_STALE");
        stale_count++;
      end
      if (speculative && !approved) begin
        if (valid || done!='0)
          $fatal(1,"WINDOW_UNAUTHORIZED_RETIRE");
        if (dut.execute_parent) begin
          if (revoked || int'(dut.index_q)!=parent_beats || dut.parent_q.epoch!=cmd.epoch ||
              dut.parent_q.tag!=cmd.tag) $fatal(1,"WINDOW_PARENT");
          parent_beats++;
        end
        if (dut.state_q == dut.SCALAR_EXEC && !canceled) begin
          if (!scalar || revoked || leaf_beats!=0 || parent_beats!=1 || child_beats!=1 ||
              dut.leaf_result_q.epoch!=cmd.epoch || dut.leaf_result_q.tag!=leaf.tag ||
              dut.leaf_value!==leaf_expected) $fatal(1,"WINDOW_SCALAR");
          leaf_beats++;
        end
        if (dut.execute_child) begin
          if (revoked || int'(dut.index_q)!=child_beats || child_beats+1!=parent_beats ||
              dut.child_q.epoch!=cmd.epoch || dut.child_q.tag!=child.tag ||
              dut.bypass_q !== expectation[child_beats][31:0])
            $fatal(1,"WINDOW_ANCESTRY");
          child_beats++;
        end
      end
      // Audit every committed byte, including a write that could be
      // hidden by a later overwrite or that writes its original value.
      for (int k=0;k<BANKS;k++) begin
        logic [7:0] mask;
        mask = dut.committed.bank_mask[k];
        if (mask!=0 && speculative && !approved) $fatal(1,"WINDOW_EARLY_WRITE");
        for (int b=0;b<8;b++) if (mask[b]) begin
          int addr;
          addr = (int'(dut.committed.bank_row[k])*BANKS+k)*8+b-256;
          if (addr<0 || addr>=64 || committed[addr] ||
              dut.committed.bank_data[k][b*8+:8]!==image[32+addr/8][8*(addr%8)+:8])
            $fatal(1,"WINDOW_COMMIT_BYTE offset=%0d",addr);
          committed[addr]=1;
        end
      end
      if (dut.collecting || dut.saving) begin
        bit [BANKS-1:0] used;
        int demand[BANKS];
        bit [LANES-1:0] lanes[BANKS];
        used = 0;
        work++;
        for (int k=0;k<BANKS;k++) begin demand[k]=0; lanes[k]=0; end
        for (int p=0;p<2*LANES;p++) begin
          int i,s,r,k;
          bit selected;
          i = int'(dut.index_q)+p/2;
          s = (dut.saving ? 2:0)+p%2;
          r = s==0 ? src_a : s==1 ? src_b : (speculative && s==3) ? 9 : 8;
          k = (r+i)%BANKS;
          selected = dut.saving ? dut.writes[p] : dut.reads[p];
          if (selected) begin
            int row;
            bit grant;
            word_t value;
            demand[k]++;
            lanes[k][p/2]=1;
            row = s*(32/BANKS)+i/BANKS;
            grant = (dut.saving ? wr[k] : rr[k]) && !used[k];
            if (i>=n || seen[s][i] || grant!=dut.grant[p] ||
                int'(dut.slot[p])!=s || int'(dut.element[p])!=i)
              $fatal(1,"WINDOW_PORT");
            if (grant) begin
              used[k]=1;
              if (dut.saving) begin
                if (!dut.versions.we[k] || int'(dut.versions.waddr[k])!=row)
                  $fatal(1,"WINDOW_WRITE_ROW");
                value = expectation[i] >> ((s-2)*(8<<size));
                if (speculative && s==3) value = consumer[i];
                if (dut.versions.wdata[k]!==32'(value & (64'hffff_ffff_ffff_ffff >> (64-(8<<size)))))
                  $fatal(1,"WINDOW_WRITE_DATA i=%0d slot=%0d",i,s);
              end else begin
                if (!dut.versions.re[k] || int'(dut.versions.raddr[k])!=row ||
                    dut.output_data[p]!==32'(fetch(r,i,size))) $fatal(1,"WINDOW_READ_DATA");
              end
              seen[s][i]=1;
            end else if (!(dut.saving ? wr[k] : rr[k])) stalls++;
          end else if (dut.grant[p]) $fatal(1,"WINDOW_ORPHAN");
        end
        if ((dut.saving ? dut.versions.we : dut.versions.re) != used) $fatal(1,"WINDOW_EXCLUSIVE");
        for (int k=0;k<BANKS;k++) if (!speculative && demand[k]>1) begin
          int count, blocked;
          count=$countones(lanes[k]);
          blocked=int'(!(dut.saving ? wr[k] : rr[k]));
          if (count inside {1,2,4})
            conflicts[size][fn][int'(dut.saving)][blocked][count==4 ? 2 : count-1]++;
        end
      end
    end
  end

  task automatic issue(logic [31:0] insn,word_t operand,bit pair=0);
    if (!ready || valid || request) $fatal(1,"WINDOW_BUSY");
    cmd.insn=insn;
    cmd.rs1=operand;
    cmd.tag++;
    cmd.pc=cmd.tag*4;
    chain=pair;
    send=1;
    @(negedge clk);
    send=0;
    chain=0;
  endtask
  task automatic finish_cmd(command_t op,word_t data=0,logic [4:0] rd=0,
                            logic [4:0] flags=0,bit illegal=0);
    completion_t expected;
    expected='{epoch:op.epoch,tag:op.tag,pc:op.pc,scalar:data,rd:rd,fflags:flags,default:'0};
    if (illegal) begin expected.trap=1; expected.cause=2; expected.tval=64'(op.insn); end
    repeat(3) begin
      if (!valid || done!==expected || request)
        $fatal(1,"WINDOW_COMPLETION tag=%0d insn=%h got=%h expected=%h",op.tag,op.insn,done,expected);
      @(negedge clk);
    end
    accept=1;
    @(negedge clk);
    accept=0;
  endtask
  task automatic config_v(int sz, length, lm=0);
    issue({1'b0,11'(sz*8+lm),5'd1,3'd7,5'd2,7'h57},64'(length));
    if (typ!=64'(sz*8+lm) || vl!=16'(length) || start!=0) $fatal(1,"WINDOW_CONFIG");
    finish_cmd(cmd,64'(length),2);
  endtask
  task automatic transfer(bit store,int r);
    issue({7'd1,5'd0,5'd1,3'd7,5'(r),store ? 7'h27 : 7'h07},64'h1000);
    for (int j=0;j<8;j++) begin
      word_t data;
      data=image[4*r+j];
      if (!request || req.write!=store || req.addr!=64'h1000+8*64'(j) || req.size!=3 ||
          req.id!={cmd.epoch,cmd.tag,16'(j),3'd0}) $fatal(1,"WINDOW_MEMORY");
      if (store) begin
        if (req.data!==data) $fatal(1,"WINDOW_READBACK r=%0d j=%0d",r,j);
        digest=(digest^req.data)*64'h100000001b3;
      end
      rsp='{id:req.id,data:data,default:'0};
      take=1;
      @(negedge clk);
      take=0;
      respond=1;
      @(posedge clk);
      if (stale || !ack) $fatal(1,"WINDOW_REPLY");
      @(negedge clk);
      respond=0;
    end
    finish_cmd(cmd);
  endtask
  task automatic begin_watch(bit spec);
    tracking=1;
    speculative=spec;
    approved=0;
    revoked=0;
    committed=0;
    leaf_beats=0;
    parent_beats=0;
    child_beats=0;
    for (int s=0;s<4;s++) seen[s]=0;
  endtask
  task automatic check_masks();
    logic [31:0] wanted;
    int bytes;
    wanted=32'((64'd1<<n)-1);
    bytes=n*(1<<size)*2;
    for (int s=0;s<4;s++) if (seen[s]!==((speculative && scalar && s==3) ? 0 : wanted))
      $fatal(1,"WINDOW_MISSING slot=%0d seen=%h want=%h",s,seen[s],wanted);
    if (speculative && scalar) bytes=32;
    if (committed!==((64'd1<<bytes)-1)) $fatal(1,"WINDOW_BYTE_COUNT");
    tracking=0;
  endtask
  task automatic vary_ports();
    timing^=timing<<13; timing^=timing>>17; timing^=timing<<5;
    rr=pressure==0 || cycles%7==0 ? '1 : BANKS'(timing);
    wr=pressure==0 || cycles%7==0 ? '1 : BANKS'(timing>>16);
  endtask
  task automatic prepare();
    config_v(3,8,1);
    for (int j=16;j<40;j++) begin
      image[j][31:0]=random_data();
      image[j][63:32]=random_data();
    end
    if (speculative) begin
      for (int j=0;j<8;j++) begin
        // Exact powers of two minus 2^-25 round back to themselves with
        // NX. The child adds two exactly or consumes a signaling NaN.
        case ((j+approvals+squashes)%4)
          0: begin expectation[j]=64'hbf800000; consumer[j]=64'h3f800000; end
          1: begin expectation[j]=64'hc0000000; consumer[j]=0; end
          2: begin expectation[j]=64'hc0800000; consumer[j]=64'hc0000000; end
          3: begin expectation[j]=64'hc1000000; consumer[j]=64'hc0c00000; end
        endcase
        if (exceptional) consumer[j]=64'h7fc00000;
        replace_element(4,j,2,expectation[j]);
        replace_element(5,j,2,exceptional ? 64'hb3000000 : 0);
      end
    end
    mirror=image;
    transfer(0,4);
    transfer(0,6);
    transfer(0,8);
    config_v(size,n);
  endtask
  task automatic readback();
    config_v(3,8,1);
    transfer(1,8);
    transfer(1,4);
    transfer(1,6);
  endtask
  task automatic run_wide(int variant);
    speculative=0;
    src_a=4+int'(random_data()%4);
    src_b=variant<2 ? src_a : variant==2 ? 9 : 4+int'(random_data()%4);
    n=32>>size;
    if (variant==1) begin src_a=5; src_b=9; end
    if (variant==3) n=0;
    if (variant==4) n=1;
    if (variant>4) n=1+int'(random_data()%unsigned'(n));
    prepare();
    for (int j=0;j<n;j++) begin
      expectation[j]=calculate(j);
      replace_element(8,j,size+1,expectation[j]);
    end
    begin_watch(0);
    issue({4'hc,2'(fn),1'b1,5'(src_a),5'(src_b),3'd2,5'd8,7'h57},0);
    while (!valid) begin
      vary_ports();
      @(negedge clk);
    end
    rr='1;
    wr='1;
    finish_cmd(cmd);
    check_masks();
    readback();
    // Feed the published EMUL=2 group to an ordinary unmodified CPU16
    // instruction. This checks both halves of every newly widened value.
    if (variant==1 || variant==5) begin
      config_v(size+1,n,1);
      issue({7'd1,5'd8,5'd8,3'd0,5'd6,7'h57},0);
      while (!valid) @(negedge clk);
      finish_cmd(cmd);
      for (int j=0;j<n;j++) replace_element(6,j,size+1,expectation[j]*2);
      config_v(3,8,1);
      transfer(1,6);
      kernels++;
    end
    trials++;
  endtask
  task automatic event_for(int why,bit matching);
    reason=2'(why);
    resolve=1;
    @(posedge clk);
    if (allowed!=matching || canceled!=(matching && why!=0)) $fatal(1,"WINDOW_RESOLUTION");
    @(negedge clk);
    resolve=0;
    if (matching && why!=0) revoked=1;
  endtask
  task automatic start_pair();
    child='0;
    child.tag=64'hc000_0000;
    child.pc=64'hd004;
    child.epoch=cmd.epoch;
    child.insn=scalar ? {7'b0100001,5'd8,5'd0,3'd2,5'd11,7'h57} :
                        {7'd1,5'd8,5'd2,3'd5,5'd9,7'h57};
    child.rs1=exceptional ? 64'hffff_ffff_7f80_0001 : 64'hffff_ffff_4000_0000;
    leaf='0;
    leaf.tag=child.tag+1;
    leaf.pc=child.pc+4;
    leaf.epoch=cmd.epoch;
    leaf.insn={exceptional ? 12'hff9 : 12'h123,5'd11,3'd0,5'd12,7'h13};
    leaf_expected={32'hffff_ffff,expectation[0][31:0]}+(exceptional ? -64'd7 : 64'd291);
    begin_watch(1);
    issue({7'd1,5'd4,5'd5,3'd1,5'd8,7'h57},0,1);
    epoch=cmd.epoch;
    tag=cmd.tag;
  endtask
  task automatic run_pair(int beat,int why,bit is_scalar,bit flags);
    int limit;
    speculative=1;
    scalar=is_scalar;
    exceptional=flags;
    src_a=4;
    src_b=5;
    n=8;
    size=2;
    pressure=1;
    prepare();
    // Reuse the same producer and child tags across changing epochs.
    cmd.epoch++;
    cmd.tag=64'h7fff_ffff;
    start_pair();
    epoch--;
    event_for(1,0);
    epoch=cmd.epoch;
    tag=child.tag;
    event_for(2,0);
    tag=cmd.tag;
    event_for(0,0);
    limit=beat==0 ? 1 : beat==1 ? 4 : 8;
    while (parent_beats<limit || child_beats<(scalar ? 1 : limit) || leaf_beats<int'(scalar)) begin
      vary_ports();
      respond=cycles%13==0;
      rsp='{id:{cmd.epoch,cmd.tag,16'd0,3'd0},fault:1,cause:5,default:'0};
      @(negedge clk);
      respond=0;
    end
    rr='1;
    wr='1;
    if (leaf_beats!=int'(scalar) || (scalar && (dut.leaf_result_q.scalar!==leaf_expected ||
        dut.leaf_result_q.rd!=12))) $fatal(1,"WINDOW_SCALAR_RESULT");
    if (dut.p_result_q.fflags!=5'(flags) ||
        dut.c_result_q.fflags!=((flags && !scalar) ? 5'd16 : 0) ||
        (scalar && dut.c_result_q.scalar!={32'hffff_ffff,expectation[0][31:0]}))
      $fatal(1,"WINDOW_FORWARD_RESULT");
    if (why!=0) begin
      // Let the final beat reach the approval barrier. Earlier kills race
      // a real private write or interrupt partially completed execution.
      if (beat==2) begin
        reason=0;
        while (!allowed) @(negedge clk);
        repeat(3) @(negedge clk);
      end
      if (parent_beats!=limit || child_beats!=(scalar ? 1 : limit)) $fatal(1,"WINDOW_CUT");
      event_for(why,1);
      repeat(3) @(negedge clk);
      if (!ready || committed!=0 || dut.p_result_q.fflags!=0 ||
          dut.c_result_q.fflags!=0 || dut.c_result_q.rd!=0 || dut.leaf_result_q!='0) $fatal(1,"WINDOW_REVOKE");
      event_for(0,0);
      tracking=0;
      ancestry[beat][why-1][int'(scalar)]++;
      squashes++;
    end else begin
      reason=0;
      while (!allowed) @(negedge clk);
      epoch--;
      event_for(0,0);
      epoch=cmd.epoch;
      tag++;
      event_for(3,0);
      tag=cmd.tag;
      event_for(0,1);
      approved=1;
      for (int j=0;j<8;j++) begin
        replace_element(8,j,2,expectation[j]);
        if (!scalar) replace_element(9,j,2,consumer[j]);
      end
      event_for(3,0);
      while (!valid) begin
        vary_ports();
        @(negedge clk);
      end
      rr='1;
      wr='1;
      finish_cmd(cmd,0,0,5'(flags));
      finish_cmd(child,scalar ? {32'hffff_ffff,expectation[0][31:0]} : 0,
                 scalar ? 11 : 0,(!scalar && flags) ? 16 : 0);
      if (scalar) finish_cmd(leaf,leaf_expected,12);
      check_masks();
      approvals++;
    end
    readback();
  endtask

  task automatic early_kill(bit reset_test);
    speculative=1;
    size=2; n=8; src_a=4; src_b=5; scalar=0; exceptional=1;
    prepare();
    start_pair();
    if (reset_test) begin
      while (child_beats<3) @(negedge clk);
      rst_n=0;
      @(negedge clk);
      tracking=0;
      rst_n=1;
      cmd.epoch++;
      @(negedge clk);
      if (!ready || valid || request || vl!=0 || !typ[63]) $fatal(1,"WINDOW_RESET");
      for (int j=0;j<128;j++) image[j]=0;
      resets++;
    end else begin
      wr=0;
      repeat(5) @(negedge clk);
      event_for(3,1);
      while (!ready) @(negedge clk);
      wr='1;
      if (parent_beats!=0 || committed!=0) $fatal(1,"WINDOW_DRAIN");
      tracking=0;
      drains++;
    end
    event_for(0,0);
    readback();
  endtask

  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=1;
    rng=seed; timing=seed^32'h87654321;
    digest=64'hcbf29ce484222325;
    rr='1; wr='1;
    cmd='0; cmd.epoch=1;
    repeat(3) @(negedge clk);
    rst_n=1;
    @(negedge clk);
    config_v(2,8);
    for (int j=0;j<3;j++) begin
      issue({6'h30,1'(j!=2),5'd4,5'd5,3'd2,5'(j==0 ? 7 : j==1 ? 4 : 8),7'h57},0);
      finish_cmd(cmd,0,0,0,1);
    end
    child='0;
    issue({7'd1,5'd4,5'd5,3'd1,5'd8,7'h57},0,1);
    finish_cmd(cmd,0,0,0,1);
    for (size=0;size<3;size++) for (fn=0;fn<4;fn++)
      for (pressure=0;pressure<2;pressure++) for (int j=0;j<10;j++) run_wide(j);
    for (int j=0;j<3;j++) for (int k=1;k<=3;k++) for (int c=0;c<2;c++) begin
      run_pair(j,k,1'(c),1);
      run_pair(2,0,1'(c),0);
    end
    for (int c=0;c<2;c++) run_pair(2,0,1'(c),1);
    early_kill(0);
    early_kill(1);
    $display("WINDOW_KERNELS count=%0d",kernels);
    for (int z=0;z<3;z++) for (int f=0;f<4;f++) for (int d=0;d<2;d++)
      for (int h=0;h<2;h++) begin
        $display("WINDOW_BANK sew=%0d op=%0d write=%0d stalled=%0d one=%0d two=%0d all=%0d",
          8<<z,f,d,h,conflicts[z][f][d][h][0],conflicts[z][f][d][h][1],conflicts[z][f][d][h][2]);
      end
    for (int j=0;j<3;j++) for (int k=0;k<3;k++) for (int c=0;c<2;c++) begin
      if (ancestry[j][k][c]!=1) $fatal(1,"WINDOW_CROSS");
      $display("WINDOW_CHAIN cut=%0d reason=%0d scalar=%0d count=%0d",j,k+1,c,ancestry[j][k][c]);
    end
    $display("WINDOW_PASS lanes=%0d banks=%0d seed=%0d wide=%0d kills=%0d approvals=%0d drains=%0d resets=%0d stalls=%0d stale=%0d work=%0d cycles=%0d digest=%h",
      LANES,BANKS,seed,trials,squashes,approvals,drains,resets,stalls,stale_count,work,cycles,digest);
    finished=1;
    if (!USE_UVM) $finish;
  end
endmodule
