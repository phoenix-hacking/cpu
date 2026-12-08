`timescale 1ns/1ps
// Independent event ledger shared by the wave-two integration benches. It
// never calls a DUT transition helper or reads private route/collector state.
// Accepted writes establish the expected replica contents; every promised
// route must deliver that retained value at its configured edge or carry a
// qualified cancellation. Counter expectations come only from public events.
module cpu14_fabric_monitor #(
  parameter int ENTRIES=16,REGS=48,BANKS=4
)(
  input logic clk_i,rst_ni,
  input logic[1:0] mode_i,read_port_limit_i,remote_port_limit_i,
  input logic[7:0] local_latency_i,remote_latency_i,
  input logic flush_i,recover_i,recover_inclusive_i,
  input logic[63:0] recover_token_i,
  input cpu11_pkg::live_t live_i[ENTRIES],
  input cpu14_scalable_pkg::route_event_t launch_i[ENTRIES][3],arrival_i[ENTRIES][3],cancel_i[ENTRIES][3],
  input cpu14_scalable_pkg::fabric_wait_event_t wait_i[ENTRIES][3],
  input cpu14_scalable_pkg::fabric_write_event_t write_i[2],
  input cpu14_scalable_pkg::fabric_debug_t debug_i,
  output logic[63:0] checks_o,
  output logic[15:0] pending_o,
  output logic[1:0] replica_reads_o
);
  /* verilator lint_off BLKSEQ */
  import cpu14_scalable_pkg::*;
  typedef logic[65:0] route_key_t;
  route_event_t pending[route_key_t];
  fabric_debug_t expected;
  logic[63:0] replica_value[2][2][2][REGS],replica_generation[2][2][2][REGS];
  bit mutate_route,mutate_counter,mutate_replica,mutation_fired;

  task automatic require(input bit condition,input string id,input string detail);
    checks_o++;
    if(!condition)$fatal(1,"%s cycle=%0d %s",id,expected.cycles,detail);
  endtask
  function automatic route_key_t route_key(input route_event_t event_record);
    return {event_record.consumer_token,event_record.source_index};
  endfunction
  function automatic bit present(input logic[63:0] token);
    bit found;
    found=0;
    for(int i=0;i<ENTRIES;i++)if(live_i[i].valid&&live_i[i].token==token)found=1;
    return found;
  endfunction
  function automatic bit killed(input logic[63:0] token);
    return flush_i||(recover_i&&(token>recover_token_i||(recover_inclusive_i&&token==recover_token_i)));
  endfunction
  task automatic identity(input route_event_t e,input int source_index);
    require(e.cycle==expected.cycles&&e.source_index==2'(source_index)&&e.consumer_token!=0,
            "CPU14_W2_ROUTE_IDENTITY","event edge, source position or owner token");
    require(int'(e.physical)<REGS&&int'(e.bank)==int'(e.physical)%BANKS&&int'(e.replica)<2,
            "CPU14_W2_ROUTE_IDENTITY","physical bank/replica mapping");
    require(mode_i==2||(e.home==0&&e.cluster==0),"CPU14_W2_ROUTE_TOPOLOGY","nonclustered mode used a remote home");
  endtask

  initial begin
    checks_o=0;pending_o=0;replica_reads_o=0;mutation_fired=0;
    mutate_route=$test$plusargs("MUTATE_ROUTE");
    mutate_counter=$test$plusargs("MUTATE_COUNTER");
    mutate_replica=$test$plusargs("MUTATE_REPLICA");
  end
  always @(posedge clk_i)begin : accepted_transfers
    route_event_t e,obligation;
    fabric_write_event_t w;
    fabric_debug_t observed;
    route_key_t key;
    int reads[2][2][BANKS],remote_used[2];
    bit found_write;
    if(!rst_ni)begin
      pending.delete();expected='0;pending_o=0;replica_reads_o=0;
      for(int ns=0;ns<2;ns++)for(int home=0;home<2;home++)for(int replica=0;replica<2;replica++)
        for(int p=0;p<REGS;p++)begin replica_value[ns][home][replica][p]=0;replica_generation[ns][home][replica][p]=0;end
    end else begin
      for(int ns=0;ns<2;ns++)for(int home=0;home<2;home++)for(int bank=0;bank<BANKS;bank++)reads[ns][home][bank]=0;
      remote_used[0]=0;remote_used[1]=0;
      require(debug_i.cycles==expected.cycles,"CPU14_W2_FABRIC_COUNTER","pre-edge cycle count");
      for(int p=0;p<2;p++)if(write_i[p].valid)begin
        w=write_i[p];
        if(mutate_replica&&!mutation_fired)begin
          w.replicas=2'b01;mutation_fired=1;$display("CPU14_W2_REPLICA_MUTATION_APPLIED token=%0d",w.token);
        end
        require(w.cycle==expected.cycles&&w.token!=0&&int'(w.physical)<REGS&&int'(w.bank)==int'(w.physical)%BANKS,
                "CPU14_W2_DURABLE_IDENTITY","durable replica-write identity");
        require(w.fp||w.physical!=0,"CPU14_W2_DURABLE_IDENTITY","integer zero cannot receive a physical write");
        require(w.replicas==2'b11,"CPU14_W2_REPLICA_MASK","every visible home replica accepts the durable value together");
        require(mode_i==2||w.cluster==0,"CPU14_W2_DURABLE_IDENTITY","nonclustered write has remote home");
        expected.durable_writes++;expected.replica_writes+=64'($countones(w.replicas));
        for(int replica=0;replica<2;replica++)if(w.replicas[replica])begin
          replica_value[int'(w.fp)][int'(w.cluster)][replica][int'(w.physical)]=w.value;
          replica_generation[int'(w.fp)][int'(w.cluster)][replica][int'(w.physical)]=w.token;
        end
      end
      // Cancellation and arrival consume old obligations before new launches.
      // A slot can change owner on this edge without aliasing the old token.
      for(int i=0;i<ENTRIES;i++)for(int s=0;s<3;s++)begin
        if(cancel_i[i][s].valid)begin
          e=cancel_i[i][s];identity(e,s);key=route_key(e);
          require(pending.exists(key)!=0,"CPU14_W2_ROUTE_CANCEL","cancellation without an accepted route");
          obligation=pending[key];obligation.cycle=e.cycle;
          require(e===obligation,"CPU14_W2_ROUTE_CANCEL","cancellation changed retained route identity or value");
          require(killed(e.consumer_token)||!present(e.consumer_token),"CPU14_W2_ROUTE_CANCEL","live surviving consumer lost its guaranteed route");
          pending.delete(key);expected.cancellations++;
        end
        if(arrival_i[i][s].valid)begin
          e=arrival_i[i][s];identity(e,s);
          require(present(e.consumer_token)&&!killed(e.consumer_token),"CPU14_W2_ROUTE_OWNER","arrival targeted a removed consumer");
          if(e.kind==ROUTE_CONSTANT)begin
            require(!e.fp&&e.physical==0&&e.generation==0&&e.value==0,
                    "CPU14_W2_CONSTANT_CAPTURE","integer x0 source is the only constant read event");
            expected.constant_captures++;
          end else begin
            key=route_key(e);require(pending.exists(key)!=0,"CPU14_W2_ROUTE_ARRIVAL","arrival without accepted route");
            obligation=pending[key];
            require(e.cycle==obligation.due_cycle,"CPU14_W2_ROUTE_LATENCY","promised arrival occurred on the wrong edge");
            if(mutate_route&&!mutation_fired)begin
              e.value^=64'b1;mutation_fired=1;$display("CPU14_W2_ROUTE_MUTATION_APPLIED token=%0d source=%0d",e.consumer_token,e.source_index);
            end
            require(e.value==obligation.value,"CPU14_W2_ROUTE_VALUE","transport changed the launch-captured value");
            obligation.cycle=e.cycle;
            require(e===obligation,"CPU14_W2_ROUTE_IDENTITY","arrival changed retained identity or generation");
            pending.delete(key);expected.arrivals++;
          end
        end
      end
      foreach(pending[k])begin
        require(pending[k].due_cycle>expected.cycles,"CPU14_W2_ROUTE_DEADLINE","accepted promise neither arrived nor carried a cancellation");
        require(present(pending[k].consumer_token)&&!killed(pending[k].consumer_token),
                "CPU14_W2_ROUTE_CANCEL","removed consumer retained an uncancelled route");
      end
      for(int i=0;i<ENTRIES;i++)for(int s=0;s<3;s++)begin
        if(launch_i[i][s].valid)begin
          e=launch_i[i][s];identity(e,s);key=route_key(e);
          require(present(e.consumer_token)&&!killed(e.consumer_token),"CPU14_W2_ROUTE_OWNER","launch has no surviving live consumer");
          require(pending.exists(key)==0,"CPU14_W2_ROUTE_DUPLICATE","second route for an outstanding source");
          require(e.due_cycle==e.cycle+64'(e.home!=e.cluster?remote_latency_i:local_latency_i),
                  "CPU14_W2_ROUTE_LATENCY","launch promise differs from configured link latency");
          require(e.due_cycle>e.cycle,"CPU14_W2_ROUTE_LATENCY","a registered route must have a future delivery edge");
          if(e.kind==ROUTE_PRF)begin
            require(e.value==replica_value[int'(e.fp)][int'(e.home)][int'(e.replica)][int'(e.physical)]&&
                    e.generation==replica_generation[int'(e.fp)][int'(e.home)][int'(e.replica)][int'(e.physical)],
                    "CPU14_W2_REPLICA_VALUE","read differs from independently recorded durable replica value/generation");
            reads[int'(e.fp)][int'(e.home)][int'(e.bank)]++;replica_reads_o[int'(e.replica)]=1;
            if(mode_i==0)require(e.replica==0,"CPU14_W2_READ_CAPACITY","central reference uses primary replica");
            else require(int'(e.replica)<int'(read_port_limit_i),"CPU14_W2_READ_CAPACITY","read used disabled replica port");
            expected.prf_reads++;
          end else begin
            require(e.kind==ROUTE_BYPASS,"CPU14_W2_ROUTE_KIND","constant source consumed a route");
            found_write=0;
            for(int p=0;p<2;p++)if(write_i[p].valid&&write_i[p].fp==e.fp&&write_i[p].physical==e.physical&&
                write_i[p].token==e.generation&&write_i[p].cluster==e.home&&write_i[p].value==e.value)found_write=1;
            require(found_write,"CPU14_W2_BYPASS_VALUE","bypass is not an actually accepted durable result");
            expected.bypass_launches++;
          end
          if(e.home!=e.cluster)begin expected.remote_launches++;remote_used[int'(e.cluster)]++;end
          else expected.local_launches++;
          pending[key]=e;
        end
        if(wait_i[i][s].valid)begin
          require(wait_i[i][s].cycle==expected.cycles&&wait_i[i][s].source_index==2'(s)&&present(wait_i[i][s].consumer_token),
                  "CPU14_W2_WAIT_IDENTITY","pending-source event identity");
          case(wait_i[i][s].kind)
            WAIT_OWNER:expected.owner_waits++;
            WAIT_BANK:expected.bank_waits++;
            WAIT_REMOTE:expected.remote_waits++;
            default:require(0,"CPU14_W2_WAIT_KIND","unknown source backpressure reason");
          endcase
        end
      end
      if(mode_i!=0)for(int ns=0;ns<2;ns++)for(int home=0;home<2;home++)for(int bank=0;bank<BANKS;bank++)
        require(reads[ns][home][bank]<=int'(read_port_limit_i),"CPU14_W2_READ_CAPACITY","accepted reads exceeded a namespace/home/bank capacity");
      for(int cluster=0;cluster<2;cluster++)require(remote_used[cluster]<=int'(remote_port_limit_i),
              "CPU14_W2_REMOTE_CAPACITY","accepted routes exceeded the directed remote link capacity");
      expected.cycles++;pending_o=16'(pending.num());expected.pending_routes=pending_o;
      #1;
      observed=debug_i;
      if(mutate_counter&&!mutation_fired&&expected.prf_reads!=0)begin
        observed.prf_reads++;mutation_fired=1;$display("CPU14_W2_COUNTER_MUTATION_APPLIED reads=%0d",expected.prf_reads);
      end
      require(observed.cycles==expected.cycles&&observed.prf_reads==expected.prf_reads&&observed.bypass_launches==expected.bypass_launches&&
              observed.local_launches==expected.local_launches&&observed.remote_launches==expected.remote_launches&&
              observed.arrivals==expected.arrivals&&observed.cancellations==expected.cancellations&&observed.constant_captures==expected.constant_captures&&
              observed.bank_waits==expected.bank_waits&&observed.remote_waits==expected.remote_waits&&observed.owner_waits==expected.owner_waits&&
              observed.durable_writes==expected.durable_writes&&observed.replica_writes==expected.replica_writes,
              "CPU14_W2_FABRIC_COUNTER","registered counters differ from independently counted accepted events");
      require(observed.pending_routes==pending_o&&observed.captured_sources<=16'(ENTRIES*3),
              "CPU14_W2_FABRIC_OCCUPANCY","route conservation or collector source bound");
    end
  end
endmodule
