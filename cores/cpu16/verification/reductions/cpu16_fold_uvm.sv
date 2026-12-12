`timescale 1ns/1ps
package cpu16_fold_uvm;
  import uvm_pkg::*;
  import cpu16_test_pkg::*;
  import cpu16_uvm_pkg::*;
  `include "uvm_macros.svh"
  typedef logic [63:0] word_t;

  // Exact encodings for the small positive integers in this campaign.
  function automatic word_t encode_value(int n, bit d);
    int top;
    word_t significand;
    if (n==0) return 0;
    top=0;
    for (int j=0;j<5;j++) if (n[j]) top=j;
    significand=64'(n)<<((d ? 52 : 23)-top);
    if (d) return {1'b0,11'(top+1023),significand[51:0]};
    return {33'd0,8'(top+127),significand[22:0]};
  endfunction

  class fold_scoreboard extends uvm_subscriber #(vector_sample);
    `uvm_component_utils(fold_scoreboard)
    int accepts, completions, trials, stores, next_word, stalls, stale;
    bit [287:0] seen;
    word_t current_tag, expected[4];
    int op, predicate, length_id;
    bit d, live;
    covergroup crossed with function sample(int code, bit wide, int pred, int span);
      operation: coverpoint code { bins kinds[] = {[0:8]}; }
      precision: coverpoint wide { bins sizes[] = {[0:1]}; }
      masking: coverpoint pred { bins policies[] = {[0:3]}; }
      length: coverpoint span { bins lengths[] = {[0:3]}; }
      fold_cross: cross operation, precision, masking, length;
    endgroup
    function new(string name, uvm_component parent);
      super.new(name,parent);
      crossed=new();
    endfunction

    // Check against integer math, independently of the FP datapath.
    function void predict(sample_t s);
      int n, acc;
      logic [3:0] enabled;
      logic [31:0] raw;
      raw=s.step.cmd.insn;
      if (raw[6:0]!=7'h57 || raw[11:7]!=24 || raw[24:20]!=8 || raw[19:15]!=16)
        $fatal(1,"CPU16_FOLD_UVM_ENCODING");
      case ({raw[31:26],raw[14:12]})
        {6'd14,3'd0}: op=0;
        {6'd14,3'd6}: op=1;
        {6'd15,3'd6}: op=2;
        {6'd14,3'd5}: op=3;
        {6'd15,3'd5}: op=4;
        {6'd1,3'd1}: op=5;
        {6'd3,3'd1}: op=6;
        {6'd5,3'd1}: op=7;
        {6'd7,3'd1}: op=8;
        default: $fatal(1,"CPU16_FOLD_UVM_OPCODE");
      endcase
      d=s.vtype==24;
      if (s.vtype!=16 && !d) $fatal(1,"CPU16_FOLD_UVM_PRECISION");
      n=int'(s.vl);
      case (n)
        0,1: length_id=n;
        3,4: length_id=n-1;
        default: $fatal(1,"CPU16_FOLD_UVM_LENGTH");
      endcase
      if (raw[25]!=(predicate==0)) $fatal(1,"CPU16_FOLD_UVM_MASK");
      case (predicate)
        0: enabled=15;
        1: enabled=0;
        2: enabled=10;
        default: enabled=7;
      endcase
      acc=2;
      for (int i=0;i<4;i++) begin
        expected[i]=d ? '1 : 64'hffffffff;
        if (i>=n || !enabled[i]) continue;
        case (op)
          0: case (i)
            0: expected[i]=encode_value(4,d);
            1: expected[i]=encode_value(2,d);
            2: expected[i]=0;
            3: expected[i]=encode_value(1,d);
          endcase
          1,3: expected[i]=encode_value(i==0 ? 5 : i,d);
          2,4: expected[i]=encode_value(i==n-1 ? 5 : i+2,d);
          5,6: acc+=i+1;
          7: if (i+1<acc) acc=i+1;
          8: if (i+1>acc) acc=i+1;
        endcase
      end
      if (n!=0 && op>=5) expected[0]=encode_value(acc,d);
    endfunction
    function void write(vector_sample t);
      sample_t s;
      s=t.pins;
      if (s.reset) return;
      if (s.stalled) stalls++;
      if (s.stale) stale++;
      if (s.accept) begin
        if (live || s.step.cmd.tag!=64'(accepts)+1) $fatal(1,"CPU16_FOLD_UVM_ISSUE");
        live=1;
        current_tag=s.step.cmd.tag;
        if (accepts%9==3) predicate=int'(s.step.cmd.rs1)-1024;
        if (accepts%9==6) predict(s);
        accepts++;
      end
      if (s.request && s.req.write) begin
        if (!live || completions%9!=8 || next_word>=4 || s.req.id.tag!=current_tag ||
            s.req.id.element!=16'(next_word) || s.req.size!=(d ? 3 : 2) ||
            s.req.addr!=64'h600+64'(next_word)*(d ? 8 : 4) ||
            s.req.data!==expected[next_word])
          $fatal(1,"CPU16_FOLD_UVM_RESULT trial=%0d op=%0d i=%0d data=%h expected=%h",trials,op,next_word,s.req.data,expected[next_word]);
        next_word++;
        stores++;
      end
      if (s.complete) begin
        if (!live || s.done.tag!=current_tag || s.done.trap || s.done.fflags!=0 ||
            s.vstart!=0) $fatal(1,"CPU16_FOLD_UVM_COMPLETION");
        live=0;
        if (completions%9==8) begin
          int index;
          index=((op*2+int'(d))*4+predicate)*4+length_id;
          if (next_word!=4 || seen[index]) $fatal(1,"CPU16_FOLD_UVM_CROSS");
          seen[index]=1;
          crossed.sample(op,d,predicate,length_id);
          trials++;
          next_word=0;
        end
        completions++;
      end
    endfunction
  endclass

  class fold_test extends uvm_test;
    `uvm_component_utils(fold_test)
    virtual cpu16_if vif;
    uvm_sequencer #(vector_item) sequencer;
    vector_monitor monitor;
    vector_driver driver;
    fold_scoreboard sb;
    function new(string name, uvm_component parent); super.new(name,parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual cpu16_if)::get(this,"","vif",vif))
        `uvm_fatal("VIF","Missing CPU16 bus")
      sequencer=new("sequencer",this);
      driver=vector_driver::type_id::create("driver",this);
      monitor=vector_monitor::type_id::create("monitor",this);
      sb=fold_scoreboard::type_id::create("sb",this);
      driver.vif=vif;
      monitor.vif=vif;
    endfunction
    function void connect_phase(uvm_phase phase);
      driver.seq_item_port.connect(sequencer.seq_item_export);
      monitor.events.connect(sb.analysis_export);
    endfunction
    function void fill(int addr, n, word_t word);
      for (int i=0;i<n;i++) vif.backing[addr+i]=word[8*i+:8];
    endfunction
    function void generate_plan(campaign plan);
      int idx[4];
      idx='{3,1,4,0};
      for (int i=0;i<4;i++) fill('h80+2*i,2,64'(idx[i]));
      fill('h400,1,15); fill('h401,1,0); fill('h402,1,10); fill('h403,1,7);
      for (int prec=0;prec<2;prec++) begin
        int sz, base;
        word_t scalar;
        sz=2+prec; base='h100+prec*256;
        scalar=encode_value(5,prec[0]);
        if (prec==0) scalar[63:32]='1;
        for (int i=0;i<4;i++) begin
          fill(base+(i<<sz),1<<sz,encode_value(i+1,prec[0]));
          fill(base+64+(i<<sz),1<<sz,encode_value(2,prec[0]));
        end
        if ($test$plusargs("UVM_BAD_INDEX")) fill('h80,2,0);
        for (int k=0;k<9;k++) for (int m=0;m<4;m++) for (int j=0;j<4;j++) begin
          int form, fn;
          form=k==0 ? 0 : k<=2 ? 6 : k<=4 ? 5 : 1;
          fn=k==0 ? 14 : k<=4 ? (k[0] ? 14 : 15) : 2*k-9;
          plan.configure(sz,0,0,4);
          plan.memory(0,8,sz,64'(base),6);
          plan.memory(0,16,k==0 ? 1 : sz,k==0 ? 'h80 : base+64,6);
          plan.xfer(0,0,0,1,0,1024+m,0,0,11,0,0,0,0,6);
          plan.memory(0,24,sz,'h500,2);
          plan.configure(sz,0,0,j<2 ? j : j+1);
          plan.math_op(fn,24,8,16,form,m!=0,scalar);
          plan.configure(sz,0,0,4);
          plan.memory(1,24,sz,'h600,6);
        end
      end
    endfunction
    task run_phase(uvm_phase phase);
      vector_sequence seq;
      phase.raise_objection(this);
      seq=vector_sequence::type_id::create("seq");
      seq.plan=new(vif.vlen,vif.seed);
      generate_plan(seq.plan);
      seq.start(sequencer);
      if (sb.live || !(&sb.seen) || sb.accepts!=2592 || sb.completions!=2592 ||
          sb.trials!=288 || sb.stores!=1152 || sb.stalls==0 || sb.stale==0)
        `uvm_fatal("FOLD","Missing observed completion, transfer or coverage")
      $display("CPU16_FOLD_UVM_PASS seed=%0d trials=%0d commands=%0d stores=%0d stalls=%0d stale=%0d",
               vif.seed,sb.trials,sb.completions,sb.stores,sb.stalls,sb.stale);
      phase.drop_objection(this);
    endtask
  endclass
endpackage

module cpu16_fold_uvm_top;
  import uvm_pkg::*;
  import cpu16_fold_uvm::*;
  bit clk;
  always #5 clk=~clk;
  cpu16_if bus(clk);
  cpu16_fixture #(.VLEN(256),.LANES(2),.WRITE_BANKS(2)) fixture(bus);
  initial begin
    bus.vlen=256;
    if (!$value$plusargs("SEED=%d",bus.seed)) bus.seed=42;
    uvm_config_db#(virtual cpu16_if)::set(null,"*","vif",bus);
    run_test("fold_test");
  end
endmodule
