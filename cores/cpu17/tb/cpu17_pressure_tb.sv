`timescale 1ns/1ps
// Fill both four-credit transport banks and all eight home slots. Keep
// the consumers stalled while peer writes invalidate the whole working set.
module cpu17_pressure_tb;
  import cpu05_pkg::*;
  import cpu17_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  logic [1:0] demand,admit,got,take,occupied;
  logic valid,ready,rv,rr,stale,peer,ack,probe,exhausted;
  logic [6:0] word_index;
  logic [63:0] payload,address;
  logic [3:0] depth[2],used;
  logic [11:0] delay_cycles;
  mem_req_t local_req[2];
  mem_rsp_t result[2];
  request_t req;
  response_t rsp;
  logic [63:0] model[128],expected[2][4];
  logic [3:0] seen[2];
  int seed,cycle;
  cpu17_memory #(.DEPTH(4)) port_unit(.clk_i(clk),.rst_ni(rst_n),.epoch_i(32'(seed)),
    .valid_i(demand),.grant_o(admit),.req_i(local_req),.returned_o(got),.take_i(take),
    .rsp_o(result),.valid_o(valid),.ready_i(ready),.req_o(req),
    .rsp_valid_i(rv),.rsp_ready_o(rr),.rsp_i(rsp),.stale_o(stale),
    .occupied_o(occupied),.exhausted_o(exhausted),.depth_o(depth));
  cpu17_home home(.clk_i(clk),.rst_ni(rst_n),.clear_i('0),.valid_i(valid),.ready_o(ready),
    .req_i(req),.delay_i(delay_cycles),.valid_o(rv),.ready_i(rr),.rsp_o(rsp),
    .peer_valid_i(peer),.peer_ready_o(ack),.peer_word_i(word_index),.peer_data_i(payload),
    .peer_mask_i('1),.probe_o(probe),.probe_addr_o(address),.occupancy_o(used));
  task automatic write_word(int w,logic [63:0] value);
    word_index=7'(w);payload=value;peer=1;
    @(posedge clk);
    if(!ack || !probe || address!=SHARED_BASE+64'(w)*8) $fatal(1,"CPU17_PEER_LOSS");
    model[w]=value;
    @(negedge clk);
    peer=0;
  endtask
  task automatic saturate(int reverse_order);
    int sent[2],observed,consumed,full_cycles,peer_count;
    logic [7:0] replies;
    response_t exp[8];
    for(int h=0;h<2;h++) begin seen[h]=0;sent[h]=0;end
    replies=0;observed=0;consumed=0;full_cycles=0;peer_count=0;
    cycle=0;take=0;
    while(consumed<8) begin
      for(int h=0;h<2;h++) begin
        int k;
        k=sent[h];
        demand[h]=k<4;
        local_req[h]='{id:16'(k),kind:MEM_READ,addr:SHARED_BASE+64'(4*h+k)*8,
                       size:3,default:0};
      end
      delay_cycles=reverse_order!=0 ? 12'd58-12'(cycle)*2 : 12'd40;
      peer=cycle>=9 && cycle<17;
      word_index=7'(cycle-9);
      payload=64'(cycle)+100;
      if(cycle>=76) take={cycle[0],!cycle[0]};
      @(posedge clk);
      if(stale || exhausted || ack!=peer || probe!=peer) $fatal(1,"CPU17_FULL_PROBE");
      if(peer) begin
        if(used!=8 || depth[0]!=4 || depth[1]!=4 || address!=SHARED_BASE+64'(word_index)*8)
          $fatal(1,"CPU17_NOT_SATURATED");
        model[word_index]=payload;
        peer_count++;
      end
      for(int h=0;h<2;h++) begin
        if(admit[h]) sent[h]++;
        if(got[h] && take[h]) begin
          int j;
          j=int'(result[h].id);
          if(j>=4 || seen[h][j] || result[h].rdata!=expected[h][j] || result[h].error)
            $fatal(1,"CPU17_CREDIT_DELIVERY");
          seen[h][j]=1;consumed++;
        end
      end
      if(valid && ready) begin
        int h,w,k;
        h=int'(req.owner.hart);w=int'(req.payload.addr[9:3]);k=int'(req.payload.id);
        if(observed>=8 || k>=4 || w!=4*h+k || req.owner.local_id!=req.payload.id ||
           req.owner.ticket!=64'(observed) || req.owner.epoch!=32'(seed)) $fatal(1,"CPU17_FULL_OWNER");
        expected[h][k]=model[w];
        exp[observed]='{req.owner,'{model[w],1'b0,1'b0,req.payload.id}};
        observed++;
      end
      if(rv) begin
        int t;
        t=int'(rsp.owner.ticket);
        if(!rr || t>=8 || replies[t] || exp[t]!==rsp ||
           (replies==0 && t!=(reverse_order!=0 ? 7 : 0))) $fatal(1,"CPU17_FULL_REPLY");
        replies[t]=1;
      end
      if(&replies && got==3 && take==0 && depth[0]==4 && depth[1]==4) full_cycles++;
      @(negedge clk);
      if(++cycle>100) $fatal(1,"CPU17_FULL_TIMEOUT");
    end
    if(occupied!=0 || used!=0 || rv || observed!=8 || replies!='1 ||
       peer_count!=8 || full_cycles<5) $fatal(1,"CPU17_FULL_DRAIN");
    $display("CPU17_FULL order=%0d held=%0d probes=%0d returns=%0d",reverse_order,full_cycles,peer_count,consumed);
  endtask

  // Negative operands distinguish signed and unsigned comparisons. The
  // other half of a word-sized operation must survive byte for byte.
  task automatic atomic_check(int hart,part,kind);
    logic [63:0] init,x,y,z,want,operand;
    logic [4:0] fn;
    logic [7:0] mask;
    int age;
    init=64'hffff_fff9_8000_0002;
    x=part==0 ? init : part==1 ? 64'h80000002 : 64'hfffffff9;
    y=13;
    case(kind)
      0:begin fn=0;z=x+y;end
      1:begin fn=1;z=y;end
      2:begin fn=4;z=x^y;end
      3:begin fn=8;z=x|y;end
      4:begin fn=12;z=x&y;end
      5:begin fn=16;z=x;end
      6:begin fn=20;z=y;end
      7:begin fn=24;z=y;end
      default:begin fn=28;z=x;end
    endcase
    mask=part==0 ? 8'hff : part==1 ? 8'h0f : 8'hf0;
    operand=part==2 ? y<<32 : y;
    want=part==0 ? z : part==1 ? {init[63:32],z[31:0]} : {z[31:0],init[31:0]};
    write_word(10,init);
    delay_cycles=3;
    take=3;
    for(int readback=0;readback<2;readback++) begin
      int h,changes;
      h=hart^readback;
      changes=0;
      local_req[h]='{kind:readback!=0 ? MEM_READ : MEM_AMO,amo:fn,id:16'(kind),
                     wstrb:readback!=0 ? 8'd0 : mask,wdata:operand,
                     addr:SHARED_BASE+80+((part==2 && readback==0) ? 4 : 0),
                     size:(part==0 || readback!=0) ? 3'd3 : 3'd2,default:0};
      demand=2'd1<<h;
      age=0;
      do begin
        @(posedge clk);
        if(stale || (probe && address!=SHARED_BASE+80)) $fatal(1,"CPU17_ATOMIC_PROBE");
        changes+=int'(probe);
        if(got[h]) begin
          if(result[h].rdata!=(readback!=0 ? want : init) || result[h].error ||
             result[h].id!=16'(kind) || changes!=1-readback)
            $fatal(1,"CPU17_ATOMIC_RESULT hart=%0d part=%0d kind=%0d",hart,part,kind);
          @(negedge clk);
          break;
        end
        if(++age>20) $fatal(1,"CPU17_ATOMIC_WAIT");
        @(negedge clk);
        demand=0;
      end while(1);
    end
    $display("CPU17_CELL V007.amo.h%0d.part%0d.fn%0d 1",hart,part,fn);
  endtask
  initial begin
    if(!$value$plusargs("SEED=%d",seed)) seed=17;
    peer=0;demand=0;take=0;delay_cycles=0;
    for(int n=0;n<2;n++) begin
      rst_n=0;
      repeat(3) @(negedge clk);
      rst_n=1;
      for(int j=0;j<8;j++) write_word(j,64'(j)+10);
      saturate(n);
    end
    for(int h=0;h<2;h++) for(int part=0;part<3;part++) for(int k=0;k<9;k++)
      atomic_check(h,part,k);
    $display("CPU17_PRESSURE_PASS seed=%0d full=2 atomic=54",seed);
    $finish;
  end
endmodule
