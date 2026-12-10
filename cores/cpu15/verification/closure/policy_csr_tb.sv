`timescale 1ns/1ps
module policy_csr_tb #(parameter int VP_ENTRIES=16,VP_THRESHOLD=2);
  localparam int COLLIDING_DOMAIN=(1<<$clog2(VP_ENTRIES))|1;
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  logic[11:0] address;
  logic read_enable,write_enable,commit,illegal,policy_change;
  logic[63:0] wdata,rdata,counters[12];
  logic[15:0] domain;
  logic[1:0] control;
  csr_state_t state;
  bit trap,mret;
  logic lookup,train,hit,predicted,accepted;
  logic[63:0] pc,train_pc,train_value,value;
  logic[15:0] lookup_domain;
  logic[1:0] confidence;
  int seed=1,cases,checks,cycles;
  int machine_writes,denied_accesses,counter_reads,flushes,predictions,trained;
  logic[15:0] expected_domain;
  logic[1:0] expected_control;
  cpu15_policy_csr dut(.clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(64'b0),
    .policy_counters_i(counters),.addr_i(address),.read_i(read_enable),.write_i(write_enable),.commit_i(commit),
    .wdata_i(wdata),.rdata_o(rdata),.illegal_o(illegal),.retire_count_i(3'b0),.fp_dirty_i(1'b0),.fp_flags_i(5'b0),
    .trap_i(trap),.trap_interrupt_i(1'b0),.trap_pc_i(64'h80000000),.trap_cause_i(64'd2),.trap_value_i(64'b0),
    .mret_i(mret),.sret_i(1'b0),.trap_target_o(),.return_target_o(),.interrupt_pending_o(),.wake_o(),
    .interrupt_cause_o(),.state_o(state),.policy_domain_o(domain),.policy_control_o(control),.policy_change_o(policy_change));
  cpu15_value_predictor #(.ENTRIES(VP_ENTRIES),.THRESHOLD(VP_THRESHOLD)) predictor(.clk,.rst_n,.enable_i(control[0]),
    .lookup_valid_i(lookup),.lookup_pc_i(pc),.lookup_domain_i(lookup_domain),
    .lookup_hit_o(hit),.predict_valid_o(predicted),.predict_value_o(value),.confidence_o(confidence),
    .train_valid_i(train),.train_committed_i(train),.train_value_valid_i(train),.train_order_valid_i(train),
    .train_squashed_i(1'b0),.train_pc_i(train_pc),.train_domain_i(domain),.train_value_i(train_value),
    .train_accepted_o(accepted),.flush_all_i(policy_change),.flush_domain_valid_i(1'b0),.flush_domain_i(16'b0));
  task automatic check(input bit good,input string why);
    checks++;if(!good)$fatal(1,"CPU15_CLOSURE_POLICY_CSR %s",why);
  endtask
  task automatic idle();
    @(negedge clk);address=0;read_enable=0;write_enable=0;commit=0;wdata=0;trap=0;mret=0;train=0;lookup=0;
  endtask
  task automatic cycle();
    @(posedge clk);cycles++;#1;
    check(domain==expected_domain&&control==expected_control,"policy state changed outside accepted machine commit");
  endtask
  task automatic csr_op(input logic[11:0] a,input bit rd,wr,do_commit,input logic[63:0] d,input bit bad);
    logic[15:0] next_domain;logic[1:0] next_control;bit change;
    idle();address=a;read_enable=rd;write_enable=wr;commit=do_commit;wdata=d;
    next_domain=expected_domain;next_control=expected_control;
    change=!bad&&wr&&do_commit&&(a==12'h7c0||a==12'h7c1);
    if(change)begin
      if(a==12'h7c0)next_control=d[1:0];else next_domain=d[15:0];
      machine_writes++;flushes++;
    end
    #1;check(illegal==bad,"CSR privilege/read-only decision differs from policy");
    check(policy_change==change,"flush event is not exactly accepted policy write");
    if(rd&&!bad)begin
      if(a==12'h7c0)check(rdata==64'(expected_control),"control WARL readback");
      if(a==12'h7c1)check(rdata==64'(expected_domain),"domain WARL readback");
      if(a>=12'h7c2&&a<=12'h7cd)begin
        check(rdata==counters[int'(a)-int'(12'h7c2)],"PMU mapped to wrong counter");counter_reads++;
      end
    end
    expected_domain=next_domain;expected_control=next_control;
    if(bad)denied_accesses++;
    cycle();cases++;
  endtask
  task automatic teach(input logic[63:0] v);
    for(int n=0;n<4;n++)begin
      idle();train=1;train_pc=64'h80000200;train_value=v;
      lookup=1;pc=train_pc;lookup_domain=domain;
      #1;check(hit==(control[0]&&n>0),"confidence history availability");
      check(predicted==(control[0]&&n>0&&n-1>=VP_THRESHOLD),"prediction crossed wrong confidence threshold");
      if(hit)check(confidence==2'(n-1),"confidence did not follow committed observation count");
      #1;check(accepted==control[0],"disabled predictor trained");
      if(accepted)trained++;
      cycle();
    end
  endtask
  task automatic lookup_check(input logic[15:0] d,input bit want_hit,want_prediction,input logic[63:0] v);
    idle();lookup=1;pc=64'h80000200;lookup_domain=d;#1;
    check(hit==want_hit&&predicted==want_prediction,"domain collision or disable exposed forbidden lookup");
    if(want_prediction)begin check(value==v,"prediction not from committed domain history");predictions++;end
    cycle();cases++;
  endtask
  initial begin
    if(!$value$plusargs("SEED=%d",seed))seed=1;
    $display("CPU15_CLOSURE_POLICY_CSR_BEGIN seed=%0d entries=%0d threshold=%0d",seed,VP_ENTRIES,VP_THRESHOLD);
    expected_domain=0;expected_control=3;rst_n=0;
    for(int n=0;n<12;n++)counters[n]=64'habc000+64'(n*17+seed);
    idle();cycle();idle();rst_n=1;cycle();
    csr_op(12'h7c0,1,0,0,0,0);
    csr_op(12'h7c1,1,1,0,64'hffff0011,0); // issued but never committed
    teach(7);lookup_check(0,1,1,7);lookup_check(16'(COLLIDING_DOMAIN),0,0,0);
    csr_op(12'h7c1,1,1,1,64'hffffffff00000000|64'(COLLIDING_DOMAIN),0);
    lookup_check(0,0,0,0);lookup_check(16'(COLLIDING_DOMAIN),0,0,0);teach(9);lookup_check(16'(COLLIDING_DOMAIN),1,1,9);lookup_check(0,0,0,0);
    csr_op(12'h7c1,1,1,1,64'(COLLIDING_DOMAIN),0); // same-value sanitation
    lookup_check(16'(COLLIDING_DOMAIN),0,0,0);
    for(int enable=0;enable<4;enable++)begin
      csr_op(12'h7c0,1,1,1,64'hfffffffffffffffc|64'(enable),0);
      teach(11);lookup_check(16'(COLLIDING_DOMAIN),enable[0],enable[0],11);
    end
    for(int n=0;n<12;n++)begin
      csr_op(12'h7c2+12'(n),1,0,0,0,0);
      csr_op(12'h7c2+12'(n),1,1,1,0,1);
    end
    csr_op(12'h340,0,1,1,64'h12345678,0);
    for(int priv=0;priv<2;priv++)begin
      csr_op(12'h300,0,1,1,64'(priv)<<11,0);
      idle();mret=1;cycle();check(state.privilege==2'(priv),"MRET did not establish requested lower privilege");
      for(int n=0;n<14;n++)begin
        csr_op(12'h7c0+12'(n),1,0,0,0,1);
        csr_op(12'h7c0+12'(n),1,1,1,0,1);
      end
      idle();trap=1;cycle();check(state.privilege==PRIV_M,"trap did not restore machine privilege");
    end
    idle();address=12'h340;read_enable=1;#1;check(rdata==64'h12345678,"custom CSR writes aliased inherited mscratch");cycle();
    // A coincident precise trap takes priority over a proposed control commit.
    idle();address=12'h7c0;write_enable=1;commit=1;wdata=0;trap=1;
    #1;check(!policy_change,"trapping instruction committed policy");cycle();cases++;
    idle();rst_n=0;expected_domain=0;expected_control=3;cycle();cases++;
    check(cases>=90&&machine_writes==6&&counter_reads==12&&denied_accesses==68&&predictions>=3&&trained>0,
      "required policy/privilege/counter interactions missing");
    $display("CPU15_CLOSURE_POLICY_CSR_PASS seed=%0d cases=%0d checks=%0d cycles=%0d machine_writes=%0d denied_accesses=%0d counter_reads=%0d flushes=%0d predictions=%0d trained=%0d",
      seed,cases,checks,cycles,machine_writes,denied_accesses,counter_reads,flushes,predictions,trained);
    $finish;
  end
  initial begin #1000000;$fatal(1,"CPU15_CLOSURE_POLICY_CSR_TIMEOUT");end
endmodule
