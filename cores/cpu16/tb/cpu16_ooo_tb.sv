`timescale 1ns/1ps
// Run a real mixed program. All observations are retirement or external bus
// transfers. No register-file peeks or writes to the core under test.
module cpu16_ooo_tb #(parameter int WIDTH=4, VLEN=256, LANES=2);
  import cpu05_pkg::*;
  localparam logic [63:0] BASE=64'h8000_0000;
  localparam logic [31:0] VSET={1'b0,11'd8,5'd4,3'd7,5'd5,7'h57};
  localparam logic [31:0] VLOAD={7'b0000001,5'd0,5'd11,3'd5,5'd8,7'h07};
  localparam logic [31:0] VSTORE={7'b0000001,5'd0,5'd12,3'd5,5'd9,7'h27};
  localparam logic [31:0] FADD={6'h00,1'b1,5'd8,5'd5,3'd5,5'd9,7'h57};
  localparam logic [31:0] FMACC={6'h2c,1'b1,5'd8,5'd8,3'd1,5'd9,7'h57};
  int unsigned fp_off_pc, fp_ops, fp_writes;
  /* verilator lint_off BLKSEQ */
  bit clk, rst_n, valid, ready, rv, rr, commit_ok;
  always #5 clk=~clk;
  mem_req_t req;
  mem_rsp_t rsp;
  retire_t trace[WIDTH];
  csr_state_t csrs;
  logic [63:0] mem[4096];
  int unsigned seed, rand_q, cycles, accepted, delay_q, faults, transfers, store_attempts;
  int unsigned load_count[8], store_count[8];
  int unsigned pc, off_pc, load_pc, store_pc, end_pc, expected_pc, records;
  bit pending, rejected, finished;
  cpu16_ooo #(.WIDTH(WIDTH),.VLEN(VLEN),.LANES(LANES)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i('0),.time_i(64'(cycles)),
    .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
    .predictive_enable_i(1'b0),.value_prediction_enable_i(1'b1),.runahead_enable_i(1'b1),
    .quiesce_i(1'b0),.warm_reset_i(1'b0),.external_coherent_idle_i(!pending&&!rv),
    .transport_recycle_ack_i(1'b0),.mode_i(2'd0),.steering_i(1'b0),.writeback_enable_i(1'b1),
    .read_port_limit_i(2'd2),.write_port_limit_i(2'd2),.remote_port_limit_i(2'd1),
    .local_latency_i(8'd1),.remote_latency_i(8'd2),.prediction_enable_i(1'b0),.gshare_i(1'b1),
    .commit_ready_i(commit_ok),.memory_policy_i(cpu11_pkg::MEM_CONSERVATIVE),
    .snoop_valid_i(1'b0),.snoop_addr_i('0),.req_valid_o(valid),.req_ready_i(ready),.req_o(req),
    .rsp_valid_i(rv),.rsp_ready_o(rr),.rsp_i(rsp),.retire_o(trace),.csr_state_o(csrs)
  );
  function automatic logic [31:0] addi(int rd, rs, imm);
    return {12'(imm),5'(rs),3'd0,5'(rd),7'h13};
  endfunction
  function automatic logic [31:0] ld(int rd, rs, imm);
    return {12'(imm),5'(rs),3'd3,5'(rd),7'h03};
  endfunction
  function automatic logic [31:0] csr(int addr, rd, rs, op=1);
    return {12'(addr),5'(rs),3'(op),5'(rd),7'h73};
  endfunction
  task automatic emit(logic [31:0] instruction);
    mem[pc/8][(pc%8)*8+:32]=instruction;
    pc+=4;
  endtask

  // The M-mode handler installs the missing second leaf PTE with a scalar
  // store. MRET restores MPRV with MPP=U. The retry must use translation.
  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=1;
    rand_q=seed|32'h8000_0000;
    mem['h300/8]=64'h8000_0000_0008_0001; // satp root at BASE+0x1000
    mem['h308/8]=64'h20200;                // MPRV, MPP=U, VS initial
    mem['h320/8]=64'h2200; // FS initial, VS initial, MPRV clear
    mem['h340/8]=64'h7f800001_3f800000; // sNaN and 1
    mem['h350/8]=64'h33800000; // half an ulp at 1
    mem['h310/8]=BASE+'h3008;
    mem['h318/8]=((BASE+'h6000)>>2)|'hd7;
    mem['h1000/8]=((BASE+'h2000)>>2)|1;
    mem['h2000/8]=((BASE+'h3000)>>2)|1;
    mem['h3000/8]=((BASE+'h4000)>>2)|'hd7;
    mem['h3008/8]=0;
    mem['h4ff8/8]=64'h0003_0002_0001_beef;
    mem['h6000/8]=64'h0007_0006_0005_0004;
    mem['h6008/8]=8;
    mem['h6040/8]='1;
    pc=0;
    emit(32'h0000_0517); // auipc x10,0
    emit(addi(1,10,'h180)); emit(csr('h305,0,1));
    off_pc=pc; emit(VSET); // VS off must trap
    emit(addi(1,10,'h200)); emit(csr('h305,0,1));
    emit(addi(1,0,-1)); emit(csr('h3b0,0,1)); // PMP TOR
    emit(addi(1,0,15)); emit(csr('h3a0,0,1));
    emit(ld(27,10,'h320));
    emit(ld(2,10,'h300)); emit(ld(3,10,'h308));
    emit(ld(14,10,'h310)); emit(ld(15,10,'h318));
    emit(csr('h180,0,2)); emit(csr('h300,0,3));
    emit(addi(4,0,8)); emit(VSET);
    emit(32'h0000_15b7); // lui x11,1
    emit(addi(12,11,64)); emit(addi(11,11,-6));
    load_pc=pc; emit(VLOAD);
    emit(addi(6,0,10));
    emit({6'd0,1'b1,5'd8,5'd6,3'd4,5'd9,7'h57}); // vadd.vx v9,v8,x6
    emit(ld(16,12,0)); // populate the scalar cache before vector writes
    store_pc=pc; emit(VSTORE);
    emit(ld(17,12,0)); emit(ld(18,12,8));
    emit(csr('hc22,19,0,2)); emit(csr('h008,20,0,2));
    emit(csr('h00f,0,5,5)); emit(csr('h00a,21,0,2)); emit(csr('h009,22,0,2));
    emit(csr('hc21,23,0,2)); emit(csr('hc20,24,0,2));
    // Keep VS enabled but turn FS off. Use a valid e32 configuration so
    // the only reason for the first FP trap is mstatus.FS.
    emit(addi(1,0,512)); emit(csr('h300,0,1));
    emit(addi(1,10,'h180)); emit(csr('h305,0,1));
    emit({2'b11,10'd16,5'd2,3'd7,5'd0,7'h57});
    emit(addi(28,10,'h340));
    emit({7'd1,5'd0,5'd28,3'd6,5'd8,7'h07}); // vle32.v
    fp_off_pc=pc; emit(FADD);
    emit(csr('h300,0,27));
    emit({12'h350,5'd10,3'd2,5'd5,7'h07}); // flw f5
    emit(csr(1,0,8,5)); // sticky DZ
    emit(csr(2,0,3,5)); // RUP
    emit(csr('h300,0,27)); // reset FS to Initial before vector retirement
    emit(FADD); // NV from sNaN and NX from the tie
    emit(csr(3,29,0,2));
    emit(addi(28,10,'h360));
    emit({7'd1,5'd0,5'd28,3'd6,5'd9,7'h27});
    emit(ld(30,28,0));
    emit(csr(1,0,0,5)); // clear accrued flags
    emit(FMACC);
    emit(csr(1,31,0,2));
    end_pc=pc; emit(32'h10500073);
    pc='h180;
    emit(csr('h341,25,0,2)); emit(addi(25,25,4)); emit(csr('h341,0,25)); emit(32'h30200073);
    pc='h200;
    emit(csr('h008,26,0,2));
    emit({7'd0,5'd15,5'd14,3'd3,5'd0,7'h23}); // sd x15,0(x14)
    emit(32'h12000073); emit(32'h30200073);
    repeat (5) @(negedge clk);
    rst_n=1;
  end

  assign ready=rst_n && !pending && !rv && (|rand_q[1:0]);
  assign commit_ok=|rand_q[4:3];
  always @(posedge clk) begin
    if (rst_n) begin
      cycles<=cycles+1;
      rand_q<={rand_q[30:0],rand_q[31]^rand_q[21]^rand_q[1]^rand_q[0]};
      if (cycles>40000) $fatal(1,"CPU16_HOST_TIMEOUT pc=%x records=%0d",expected_pc,records);
      if (rv && rr) rv<=0;
      if (pending) begin
        if (delay_q==0) begin pending<=0;rv<=1;end
        else delay_q<=delay_q-1;
      end
      if (valid && ready) begin
        logic [31:0] addr;
        bit bad_store;
        addr=req.addr[31:0]-32'h80000000;
        if (req.addr<BASE || req.addr>=BASE+'h8000) $fatal(1,"CPU16_HOST_ADDRESS %x",req.addr);
        bad_store=req.kind==MEM_WRITE && addr=='h6044 && !rejected;
        accepted<=accepted+1;
        pending<=1;delay_q<=32'(rand_q[7:6]);
        rsp<='{id:req.id,rdata:mem[addr/8],error:bad_store,sc_success:0};
        if (req.kind==MEM_WRITE) begin
          if (addr>='h6040 && addr<'h6050) begin
            store_attempts<=store_attempts+1;
            if (req.size!=1 || req.wstrb!=(8'd3<<addr[2:0])) $fatal(1,"CPU16_HOST_STROBE");
            if (bad_store) rejected<=1;
            else store_count[(addr-'h6040)/2]<=store_count[(addr-'h6040)/2]+1;
          end else if (addr=='h360 || addr=='h364) begin
            if (req.size!=2 || req.wstrb!=(8'd15<<addr[2:0]) || addr!='h360+4*fp_writes)
              $fatal(1,"CPU16_HOST_FP_STORE");
            fp_writes<=fp_writes+1;
          end else if (addr!='h3008) $fatal(1,"CPU16_HOST_UNEXPECTED_WRITE %x",addr);
          for(int b=0;b<8;b++) if(!bad_store && req.wstrb[b])
            mem[addr/8][8*b+:8]<=req.wdata[8*b+:8];
        end else if (!req.instruction && req.size==1) begin
          int unsigned index;
          if (addr>='h4ffa && addr<'h5000) index=(addr-'h4ffa)/2;
          else if (addr>='h6000 && addr<'h600a) index=3+(addr-'h6000)/2;
          else $fatal(1,"CPU16_HOST_TRANSLATION %x",addr);
          load_count[index]<=load_count[index]+1;
          transfers<=transfers+1;
        end
      end
    end
  end

  task automatic check_rd(retire_t r,logic [63:0] value);
    if (!r.rd_write || r.rd_data!==value) $fatal(1,"CPU16_HOST_X%0d wanted=%h got=%h",r.rd,value,r.rd_data);
  endtask
  always @(posedge clk) if (rst_n) begin
    for (int l=0;l<WIDTH;l++) if (trace[l].valid) begin
      retire_t r;
      r=trace[l];
      if ($test$plusargs("TRACE")) $display("pc=%x insn=%x trap=%b cause=%x tval=%x rd=%d data=%x",
        r.pc,r.insn,r.trap,r.cause,r.tval,r.rd,r.rd_data);
      if (r.pc!=BASE+64'(expected_pc) || r.insn!==mem[expected_pc/8][(expected_pc%8)*8+:32])
        $fatal(1,"CPU16_HOST_ORDER wanted=%x got=%x",expected_pc,r.pc);
      records++;
      if (r.trap) begin
        if (l!=0 || r.rd_write) $fatal(1,"CPU16_HOST_PRECISE");
        case (faults)
          0: if (expected_pc!=off_pc || r.cause!=2 || r.tval!=64'(VSET)) $fatal(1,"CPU16_HOST_VS_OFF");
          1: if (expected_pc!=load_pc || r.cause!=13 || r.tval!='h1000 || transfers!=3)
               $fatal(1,"CPU16_HOST_PAGE cause=%0d va=%x transfers=%0d",r.cause,r.tval,transfers);
          2: if (expected_pc!=store_pc || r.cause!=7 || r.tval!='h1044 || store_attempts!=3)
               $fatal(1,"CPU16_HOST_ACCESS");
          3: if (expected_pc!=fp_off_pc || r.cause!=2 || r.tval!=64'(FADD) ||
                 r.fflags!=0 || csrs.mstatus[14:13]!=0) $fatal(1,"CPU16_HOST_FS_OFF");
          default: $fatal(1,"CPU16_HOST_EXTRA_TRAP cause=%0d tval=%x pc=%x",r.cause,r.tval,r.pc);
        endcase
        expected_pc=faults==0 || faults==3 ? 'h180 : 'h200;
        faults++;
      end else begin
        if (r.insn==32'h30200073) expected_pc=faults==1 ? off_pc+4 : faults==2 ? load_pc : faults==3 ? store_pc : fp_off_pc+4;
        else expected_pc+=4;
        if (r.insn==VSET) check_rd(r,8);
        case (r.insn)
          // The public retirement trace and the updated CSR are both registered.
          csr('h300,0,27): if (csrs.mstatus[14:13]!=1) $fatal(1,"CPU16_HOST_FP_INITIAL");
          FADD,FMACC: begin
            if (r.rd_write || r.fp_write || r.fflags !== 5'h11 ||
                csrs.mstatus[14:13]!=3) $fatal(1,"CPU16_HOST_FP_FLAGS flags=%h fs=%h rd=%b fd=%b",r.fflags,csrs.mstatus[14:13],r.rd_write,r.fp_write);
            fp_ops++;
          end
          csr(3,29,0,2): begin
            check_rd(r,64'h79);
            if (csrs.mstatus[14:13]!=3) $fatal(1,"CPU16_HOST_FP_DIRTY");
          end
          ld(30,28,0): check_rd(r,64'h7fc00000_3f800001);
          csr(1,31,0,2): check_rd(r,64'h11);
          ld(16,12,0): check_rd(r,'1);
          ld(17,12,0): check_rd(r,64'h000e_000d_000c_000b);
          ld(18,12,8): check_rd(r,64'h0012_0011_0010_000f);
          csr('hc22,19,0,2): check_rd(r,64'(VLEN/8));
          csr('h008,20,0,2): check_rd(r,0);
          csr('h00a,21,0,2): check_rd(r,2);
          csr('h009,22,0,2): check_rd(r,1);
          csr('hc21,23,0,2): check_rd(r,8);
          csr('hc20,24,0,2): check_rd(r,8);
          csr('h008,26,0,2): check_rd(r,faults==2 ? 3 : 2);
          default: ;
        endcase
        if (r.pc==BASE+64'(end_pc)) finished=1;
      end
    end
    if (finished) begin
      if (faults!=4 || fp_ops!=2 || fp_writes!=2 || transfers!=8 || store_attempts!=9 || csrs.mstatus[10:9]!=3 ||
          !csrs.mstatus[63] || !rejected) $fatal(1,"CPU16_HOST_INCOMPLETE");
      for(int i=0;i<8;i++) if(load_count[i]!=1 || store_count[i]!=1)
        $fatal(1,"CPU16_HOST_DUPLICATE element=%0d",i);
      $display("CPU16_OOO_PASS width=%0d seed=%0d records=%0d traps=%0d loads=%0d store_attempts=%0d fp=%0d fp_stores=%0d requests=%0d cycles=%0d",
        WIDTH,seed,records,faults,transfers,store_attempts,fp_ops,fp_writes,accepted,cycles);
      $finish;
    end
  end
endmodule
