`timescale 1ns/1ps
// Independent per-agent held requests. The clock schedule guarantees at
// least one unblocked return turn every eight cycles for every message.
module cpu18_stress_tb;
  import cpu18_pkg::*;
  bit clk,rst_n,hashed;
  always #5 clk=~clk;
  logic [15:0] epoch;
  mask_t valid,take,reply,accept,pending,active,retry,busy,exhausted,fired;
  req_t req[8];
  rsp_t rsp[8];
  flow_t flow[8];
  packet_t replay[8];
  event_t ev[8];
  review_t view[8];
  pmu_t pmu;
  logic snoop;
  logic [19:0] snoop_line;
  mask_t snoop_mask;
  int submitted,completed,rejected,stale,probes,acks,dirty,direct,cycles,max_age;
  int agents,seed,peak,offered[8],classes[6],hot,concurrent;
  logic [31:0] random_state;
  cpu18_core dut(.restart_i(1'b0),.reduced_i(1'b0),.clear_i(16'b0),
    .restart_ready_o(),.restarted_o(),.epoch_o(),.clk_i(clk),.rst_ni(rst_n),.hash_i(hashed),.epoch_i(epoch),
    .valid_i(valid),.ready_o(take),.req_i(req),.valid_o(reply),.ready_i(accept),.rsp_o(rsp),
    .flow_i(flow),.replay_i(replay),.event_o(ev),.review_o(view),.pending_o(pending),
    .active_o(active),.retry_o(retry),.busy_o(busy),.exhausted_o(exhausted),
    .snoop_o(snoop),.snoop_line_o(snoop_line),.snoop_mask_o(snoop_mask),.pmu_o(pmu));
  cpu18_monitor monitor(.*);
  function automatic logic [31:0] step(logic [31:0] v);
    logic [31:0] x;
    x=v^(v<<13);x=x^(x>>17);return x^(x<<5);
  endfunction
  always @(posedge clk) if(rst_n) begin
    fired=valid & take;
    if(cycles>300000 || |exhausted) $fatal(1,"C18_STRESS_TIMEOUT");
    if($countones(busy)>peak) peak=$countones(busy);
    if($countones(busy)>1) concurrent++;
    for(int i=0;i<8;i++) if(fired[i]) classes[req[i].op]++;
  end
  initial begin
    if(!$value$plusargs("AGENTS=%d",agents) || !$value$plusargs("SEED=%d",seed))
      $fatal(1,"C18_STRESS_SEED");
    hashed=seed[0];epoch=16'(seed);random_state=seed;
    valid=0;accept=0;fired=0;
    for(int i=0;i<8;i++) begin req[i]='0;replay[i]='0;flow[i]='0;end
    repeat(4) @(negedge clk);
    rst_n=1;
    // Guarantee one initial wave with a unique home per source. Random
    // demand can collide at a home and cannot guarantee peak concurrency.
    for(int i=0;i<agents;i++) begin
      req[i]='{GETM,{17'b0,3'(i),4'b0},64'(i+1),'1,8'hff,1'b0,1'b0,1'b0,1'b0,5'd0};
      valid[i]=1;
    end
    @(negedge clk);
    if(fired!=8'((1<<agents)-1)) $fatal(1,"C18_STRESS_START");
    do begin
      for(int i=0;i<8;i++) begin
        bit fair;
        logic [31:0] x;
        fair=((cycles+i)%8==0);
        random_state=step(random_state);x=random_state;
        accept[i]=fair || x[19];
        flow[i]=fair ? '1 : flow_t'(x[17:0]);
        if(fired[i]) valid[i]=0;
        if(!valid[i] && i<agents && offered[i]<2048 && x[20]) begin
          random_state=step(random_state);x=random_state;
          valid[i]=1;
          case(x[3:0])
            0,1,2,3,4:req[i].op=GETS;
            5,6,7,8,9,10,11:req[i].op=GETM;
            12:req[i].op=PUTS;
            13:req[i].op=PUTM;
            14:req[i].op=DROP_DATA;
            default:req[i].op=RECALL;
          endcase
          // Mix true sharing, set thrash and unrelated homes.
          req[i].addr={12'b0,x[4] ? x[12:5] : {5'b0,x[7:5]},x[13],3'b0};
          if(!x[4]) hot++;
          req[i].bytes=x[21:14]|1;
          req[i].direct=x[22];req[i].try_only=x[23] && x[24];
          req[i].hart=x[25];req[i].tag=8'(offered[i]);
          random_state=step(random_state);req[i].data={random_state,x};
          offered[i]++;
        end
      end
      @(negedge clk);
    end while(completed<agents*2049);
    repeat(2) @(negedge clk);
    for(int i=0;i<6;i++) if(classes[i]==0) $fatal(1,"C18_CLASS");
    if(submitted!=agents*2049 || completed!=submitted || stale!=0 || probes!=acks ||
       dirty==0 || direct==0 || direct==dirty || rejected==0 || pmu.grants+rejected!=completed ||
       peak!=agents || concurrent==0 || |(pending|busy|active|reply))
      $fatal(1,"C18_STRESS_COUNTS submitted=%0d completed=%0d stale=%0d probes=%0d acks=%0d dirty=%0d direct=%0d rejected=%0d grants=%0d peak=%0d concurrent=%0d residue=%h",submitted,completed,stale,probes,acks,dirty,direct,rejected,pmu.grants,peak,concurrent,(pending|busy|active|reply));
    $display("C18_STRESS_PASS seed=%0d agents=%0d hash=%0d accepted=%0d completed=%0d grants=%0d retry=%0d dirty=%0d direct=%0d probes=%0d acks=%0d hot=%0d cycles=%0d concurrent=%0d peak=%0d max_age=%0d",
      seed,agents,hashed,submitted,completed,pmu.grants,rejected,dirty,direct,probes,acks,hot,cycles,concurrent,peak,max_age);
    $finish;
  end
endmodule
