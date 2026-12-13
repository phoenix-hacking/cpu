`timescale 1ns/1ps
// Drive the same per-hart redirect selection and registered completion
// buffers as the private backends on the shared allocation boundary.
module cpu17_pool_tb;
  import cpu17_pkg::*;
  import cpu08_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  int seed,epoch;
  logic [1:0] enabled,offers[2],admit[2];
  demand_t needs[2][2],model[2][32];
  event_t alloc[2][2],retire[2][2];
  credit_t slot[8];
  cut_t cut[2];
  counts_t counts[2];
  logic [7:0] freed,killed;
  cpu17_pool #(.WIDTH(2)) pool(.static_i(1'b0),.clk_i(clk),.rst_ni(rst_n),.epoch_i(epoch),.enabled_i(enabled),
    .offer_i(offers),.need_i(needs),.admit_o(admit),.alloc_i(alloc),.retire_i(retire),
    .cut_i(cut),.slot_o(slot),.counts_o(counts),.free_o(freed),.kill_o(killed));
  logic [1:0] branch,load,value;
  result_t incoming[2][2],outgoing[2][2];
  logic [1:0] accepted[2],wrote[2];
  logic [63:0] target[2];
  cpu14_completion_pkg::completion_debug_t debug[2];
  for(genvar h=0;h<2;h++) begin: hart
    cpu11_pkg::live_t live[8];
    logic inclusive,from_value;
    logic [1:0] provisional;
    always_comb begin
      for(int j=0;j<8;j++) begin
        live[j]='0;
        live[j].valid=slot[j].valid && slot[j].hart==bit'(h);
        live[j].issued=1;
        live[j].token=slot[j].token;
        live[j].uop.kind=branch[h] && slot[j].token==11 ? OP_CONTROL : OP_ALU;
        live[j].uop.predicted_pc=64'h804;
      end
    end
    assign cut[h].kind=!inclusive ? BRANCH : from_value ? VALUE_REPLAY : LOAD_REPLAY;
    assign provisional={outgoing[h][1].valid,outgoing[h][0].valid};
    cpu17_redirect redirect(.flush_i(1'b0),.retire_flush_i(1'b0),.retire_pc_i('0),
      .load_i(load[h]),.load_token_i(64'd11),.load_pc_i(64'h900),
      .value_i(value[h]),.value_token_i(64'd11),.value_pc_i(64'ha00),
      .query_i(1'b0),.query_token_i('0),.repair_i(1'b0),.live_i(live),
      .offer_i(outgoing[h]),.provisional_i(provisional),.from_value_o(from_value),
      .redirect_o(cut[h].valid),.token_o(cut[h].token),.inclusive_o(inclusive),
      .pc_o(target[h]),.durable_o(wrote[h]));
    cpu14_completion_buffer #(.INPUTS(2),.ENTRIES(8)) buffer_unit(.clk_i(clk),.rst_ni(rst_n),
      .result_i(incoming[h]),.ready_o(accepted[h]),.live_i(live),.flush_i(1'b0),
      .recover_i(cut[h].valid),.recover_inclusive_i(inclusive),.recover_token_i(cut[h].token),
      .offer_o(outgoing[h]),.accept_i(wrote[h]),.debug_o(debug[h]));
  end
  task automatic clear_events();
    branch=0;load=0;value=0;
    for(int h=0;h<2;h++) begin
      offers[h]=0;
      for(int l=0;l<2;l++) begin
        alloc[h][l]='0;retire[h][l]='0;needs[h][l]='0;incoming[h][l]='0;
      end
    end
  endtask
  // Reference membership is indexed solely by hart and local age, never
  // by the allocator's free list, victim selection or occupancy counts.
  task automatic verify();
    bit seen[2][32];
    int n;
    for(int j=0;j<8;j++) if(slot[j].valid) begin
      int h,t;
      h=int'(slot[j].hart);t=int'(slot[j].token);
      if(t>=32 || seen[h][t] || slot[j].epoch!=epoch || model[h][t]==0 ||
         slot[j].need!=model[h][t]) $fatal(1,"CPU17_POOL_OWNER");
      seen[h][t]=1;
    end
    for(int h=0;h<2;h++) for(int r=0;r<6;r++) begin
      n=0;
      for(int t=0;t<32;t++) begin
        if(seen[h][t]!=(model[h][t]!=0)) $fatal(1,"CPU17_POOL_LOST");
        n+=int'(model[h][t][r]);
      end
      if(n!=int'(counts[h][r])) $fatal(1,"CPU17_POOL_COUNT");
    end
  endtask
  task automatic tick();
    @(negedge clk);
    clear_events();
    verify();
  endtask
  task automatic reset();
    rst_n=0;epoch++;enabled=3;clear_events();
    for(int h=0;h<2;h++) for(int t=0;t<32;t++) model[h][t]=0;
    tick();
    rst_n=1;
  endtask
  task automatic request(int h,t,r,bit allowed);
    offers[h][0]=1;needs[h][0]=1;needs[h][0][r]=1;
    #1;
    if(admit[h][0]!=allowed) $fatal(1,"CPU17_POOL_EXPECT h=%d t=%d r=%d allow=%d",h,t,r,allowed);
    if(allowed) begin
      alloc[h][0]='{1'b1,64'(t)};
      model[h][t]=needs[h][0];
    end
    tick();
  endtask
  task automatic capacity(int h,r,bit sibling);
    int limit,quota;
    reset();
    enabled[1-h]=sibling;
    quota=r<4 ? 2 : 1;
    limit=r==0 ? 8 : r<4 ? 6 : 4;
    if(sibling) request(1-h,1,r,1);
    for(int n=0;n<=limit-(sibling ? quota : 0);n++) begin
      if(n==quota-1 || n==quota || n==quota+1)
        $display("CPU17_CELL V004.h%0d.resource%0d.level%0d.active%0b 1",h,r,n-quota+1,sibling);
      request(h,n+1,r,n<limit-(sibling ? quota : 0));
    end
    if(sibling) begin
      for(int t=2;t<=quota;t++) request(1-h,t,r,1);
      request(1-h,quota+1,r,0);
    end
    if(int'(counts[0][r])+int'(counts[1][r])!=limit) $fatal(1,"CPU17_POOL_NOT_FULL");
  endtask
  task automatic recover(int h,kind);
    int s,old_slot;
    s=1-h;
    reset();
    for(int t=10;t<=12;t++) request(h,t,0,1);
    for(int t=10;t<=12;t++) request(s,t,0,1);
    old_slot=-1;
    for(int j=0;j<8;j++) if(slot[j].valid && slot[j].hart==bit'(h) &&
        slot[j].token==64'(kind==0 ? 12 : 11)) old_slot=j;
    if(old_slot<0) $fatal(1,"CPU17_POOL_SETUP");
    for(int i=0;i<2;i++) for(int p=0;p<2;p++) begin
      incoming[i][p]='{valid:1,token:64'(11+p),value:64'(100*i+p),next_pc:64'h880,default:'0};
    end
    tick();tick();
    case(kind)
      0:branch[h]=1;
      1:value[h]=1;
      2:load[h]=1;
      default:$fatal(1,"CPU17_BAD_KIND");
    endcase
    retire[s][0]='{1'b1,64'd10};
    offers[s]=3;needs[s][0]=1;needs[s][1]=1;
    #1;
    if(!cut[h].valid || cut[h].token!=11 || int'(cut[h].kind)!=kind || cut[s].valid ||
       target[h]!=(kind==0 ? 64'h880 : kind==1 ? 64'ha00 : 64'h900) ||
       wrote[h]!=(kind==0 ? 1 : 0) || wrote[s]!=3 || !killed[old_slot] ||
       $countones(killed)!=(kind==0 ? 1 : 2) || $countones(freed)!=1 || admit[s]!=3)
      $fatal(1,"CPU17_POOL_CUT");
    model[h][12]=0;
    if(kind!=0) model[h][11]=0;
    model[s][10]=0;
    for(int p=0;p<2;p++) begin
      alloc[s][p]='{1'b1,64'(13+p)};
      model[s][13+p]=1;
    end
    tick();
    if(!slot[old_slot].valid || slot[old_slot].hart!=bit'(s) ||
       slot[old_slot].token!=13 || debug[s].durable!=2 ||
       debug[h].durable!=64'(kind==0)) $fatal(1,"CPU17_POOL_REUSE");
    // Replay a stale result after physical reuse while the sibling returns
    // a fresh result to that exact slot. Only its data may become durable.
    incoming[h][0]='{valid:1,token:64'd12,value:'1,default:'0};
    incoming[s][0]='{valid:1,token:64'd13,value:64'h5517,default:'0};
    tick();tick();
    if(wrote[h]!=0 || wrote[s]!=1 || outgoing[s][0].value!=64'h5517 ||
       outgoing[s][0].token!=13) $fatal(1,"CPU17_POOL_STALE");
    tick();
    if(debug[s].durable!=3 || debug[h].discarded!=64'(kind==0 ? 2 : 3))
      $fatal(1,"CPU17_POOL_TERMINAL");
    $display("CPU17_CELL V003.h%0d.cut%0d.alloc_free_wb 1",h,kind);
  endtask
  task automatic contention();
    int winner,last,won[2],gap[2],maximum[2];
    reset();
    // Seven outstanding ROB-only reservations leave a single contested
    // credit. Simultaneous release and reallocation must alternate winners.
    for(int t=1;t<=4;t++) request(0,t,0,1);
    for(int t=1;t<=3;t++) request(1,t,0,1);
    last=-1;
    for(int t=6;t<30;t++) begin
      if(last>=0) begin
        retire[last][0]='{1'b1,64'(t-1)};
        model[last][t-1]=0;
      end
      for(int h=0;h<2;h++) begin offers[h]=1;needs[h][0]=1;end
      #1;
      if(!$onehot({admit[1],admit[0]})) $fatal(1,"CPU17_CREDIT_ARBITRATION");
      winner=int'(admit[1][0]);
      if(winner==last) $fatal(1,"CPU17_CREDIT_STARVATION");
      alloc[winner][0]='{1'b1,64'(t)};
      model[winner][t]=1;
      for(int h=0;h<2;h++) begin
        gap[h]++;
        if(gap[h]>maximum[h]) maximum[h]=gap[h];
        if(h==winner) begin gap[h]=0;won[h]++;end
      end
      last=winner;
      tick();
    end
    for(int h=0;h<2;h++) begin
      if(won[h]!=12 || maximum[h]!=2) $fatal(1,"CPU17_CREDIT_GAP");
      $display("CPU17_CELL V005.port7.continuous.finite.hart%0d %0d",h,won[h]);
      $display("CPU17_GAP port=7 hart=%0d longest=%0d bound=2",h,maximum[h]);
    end
  endtask
  initial begin
    if(!$value$plusargs("SEED=%d",seed)) seed=17;
    epoch=seed;
    for(int h=0;h<2;h++) begin
      for(int r=0;r<6;r++) for(int a=0;a<2;a++) capacity(h,r,bit'(a));
      for(int k=0;k<3;k++) recover(h,k);
    end
    contention();
    $display("CPU17_POOL_PASS seed=%0d recovery=6 quotas=72",seed);
    $finish;
  end
endmodule
