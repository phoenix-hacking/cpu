`timescale 1ns/1ps
module cpu15_runahead_operand_fabric #(
  parameter int ENTRIES=16,REGS=48,BANKS=4
)(
  input logic clk_i,rst_ni,
  input logic restore_i,
  input logic restore_mask_i[2][REGS],
  input logic[63:0] restore_value_i[2][REGS],
  input logic predictive_enable_i,
  input cpu15_integration_pkg::speculative_value_t value_offer_i,
  output cpu15_integration_pkg::value_prediction_use_t value_use_o[ENTRIES][3],
  input cpu08_pkg::issue_t producer_i[cpu08_pkg::FU_COUNT],
  input logic[cpu08_pkg::FU_COUNT-1:0] producer_accept_i,
  input cpu08_pkg::result_t producer_result_i[cpu08_pkg::FU_COUNT],
  output cpu14_qualification_pkg::prediction_event_t prediction_o[ENTRIES][3],prediction_cancel_o[ENTRIES][3],
  output cpu14_qualification_pkg::prediction_debug_t prediction_debug_o,
  input logic[1:0] mode_i,read_port_limit_i,remote_port_limit_i,
  input logic[7:0] local_latency_i,remote_latency_i,
  input cpu14_scalable_pkg::scalable_owner_t owner_i[2][REGS],
  input cpu14_scalable_pkg::scalable_consumer_t consumer_i[ENTRIES],
  input cpu14_scalable_pkg::scalable_write_t write_i[2],
  input logic flush_i,recover_i,recover_inclusive_i,
  input logic[63:0] recover_token_i,
  output logic[2:0] source_ready_o[ENTRIES],
  output logic[2:0][63:0] source_value_o[ENTRIES],
  output logic[63:0] snapshot_o[2][REGS],
  output cpu14_scalable_pkg::route_event_t launch_event_o[ENTRIES][3],
  output cpu14_scalable_pkg::route_event_t arrival_event_o[ENTRIES][3],
  output cpu14_scalable_pkg::route_event_t cancel_event_o[ENTRIES][3],
  output cpu14_scalable_pkg::fabric_wait_event_t wait_event_o[ENTRIES][3],
  output cpu14_scalable_pkg::fabric_write_event_t write_event_o[2],
  output cpu14_scalable_pkg::fabric_debug_t debug_o
);
  import cpu14_scalable_pkg::*;
  import cpu14_qualification_pkg::*;
  import cpu08_pkg::*;
  import cpu15_integration_pkg::*;
  logic unused_value_pc;
  assign unused_value_pc=^value_offer_i.pc;
  localparam int ROWS=(REGS+BANKS-1)/BANKS;
  localparam int REQUESTS=ENTRIES*SCALABLE_SOURCES;
  localparam int BANK_BITS=BANKS>1?$clog2(BANKS):1;
  localparam int ROW_BITS=ROWS>1?$clog2(ROWS):1;
  localparam int ENTRY_BITS=ENTRIES>1?$clog2(ENTRIES):1;

  // Replicas provide read ports inside each producing cluster. A consumer in
  // the other cluster still needs an explicitly admitted inter-cluster route.
  logic[63:0] value_q[2][2][2][BANKS][ROWS];
  logic[63:0] generation_q[2][2][2][BANKS][ROWS];
  scalable_consumer_t consumer_q[ENTRIES],consumer_d[ENTRIES];
  logic[2:0] captured_q[ENTRIES],captured_d[ENTRIES];
  logic[2:0][63:0] operand_q[ENTRIES],operand_d[ENTRIES];
  route_event_t route_q[ENTRIES][3],route_d[ENTRIES][3];
  logic value_route_q[ENTRIES][3],value_route_d[ENTRIES][3];
  value_prediction_owner_t value_owner_q[ENTRIES][3],value_owner_d[ENTRIES][3];
  fabric_debug_t counters_q,counters_d;
  int unsigned priority_q;
  logic configuration_seen_q;
  logic[21:0] configuration_q,configuration;
  logic[1:0] write_ok;
  prediction_event_t prediction_q[ENTRIES][3],prediction_d[ENTRIES][3];
  prediction_debug_t prediction_counts_q,prediction_counts_d;
  // A reserved remote launch preempts ordinary traffic on the following edge.
  // Limit reservation epochs to REQUESTS+1 cycles: between epochs every normal
  // requester receives a complete rotating-priority sweep. Local reservations
  // do not consume the directed link and can be admitted every cycle.
  int unsigned prediction_epoch_q;

  assign configuration={mode_i,read_port_limit_i,remote_port_limit_i,
                        local_latency_i,remote_latency_i};

  function automatic logic killed(input logic[63:0] token);
    return flush_i||(recover_i&&(token>recover_token_i||
                                  (recover_inclusive_i&&token==recover_token_i)));
  endfunction

  function automatic route_event_t route_description(
    input scalable_consumer_t consumer,input int source_index,
    input route_kind_t kind,input logic[63:0] value,input logic[1:0] replica,
    input logic[63:0] due_cycle
  );
    route_event_t event_record;
    event_record='0;
    event_record.valid=consumer.valid;
    event_record.kind=kind;
    event_record.cycle=counters_q.cycles;
    event_record.due_cycle=due_cycle;
    event_record.consumer_token=consumer.token;
    event_record.source_index=2'(source_index);
    event_record.fp=consumer.source[source_index].fp;
    event_record.physical=consumer.source[source_index].physical;
    event_record.generation=consumer.source[source_index].generation;
    event_record.home=consumer.source[source_index].home;
    event_record.cluster=consumer.cluster;
    event_record.bank=8'(int'(consumer.source[source_index].physical)%BANKS);
    event_record.replica=replica;
    event_record.value=value;
    return event_record;
  endfunction

  function automatic fabric_wait_event_t wait_description(
    input scalable_consumer_t consumer,input int source_index,
    input fabric_wait_kind_t kind
  );
    fabric_wait_event_t event_record;
    event_record='0;
    event_record.valid=consumer.valid;
    event_record.kind=kind;
    event_record.cycle=counters_q.cycles;
    event_record.consumer_token=consumer.token;
    event_record.source_index=2'(source_index);
    event_record.fp=consumer.source[source_index].fp;
    event_record.physical=consumer.source[source_index].physical;
    event_record.generation=consumer.source[source_index].generation;
    event_record.home=consumer.source[source_index].home;
    event_record.cluster=consumer.cluster;
    event_record.bank=8'(int'(consumer.source[source_index].physical)%BANKS);
    return event_record;
  endfunction

  // Keep observation-only q paths in a separate process. In particular, an
  // LSQ replay can drive recover_i without feeding back through source_ready_o.
  always_comb begin : observations
    int pending_routes,captured_sources,pending_predictions;
    pending_routes=0;captured_sources=0;pending_predictions=0;
    for(int n=0;n<2;n++)for(int p=0;p<REGS;p++)begin
      snapshot_o[n][p]=value_q[owner_i[n][p].cluster][0][n][p%BANKS][p/BANKS];
      if(n==0&&p==0)snapshot_o[n][p]=0;
    end
    for(int e=0;e<ENTRIES;e++)begin
      source_ready_o[e]='0;source_value_o[e]='0;
      if(consumer_q[e].valid&&consumer_i[e].valid&&consumer_q[e].token==consumer_i[e].token)begin
        source_ready_o[e]=captured_q[e];source_value_o[e]=operand_q[e];
      end
      for(int s=0;s<3;s++)if(consumer_q[e].valid)begin
        if(route_q[e][s].valid)pending_routes++;
        if(prediction_q[e][s].valid)pending_predictions++;
        if(consumer_q[e].source[s].used&&captured_q[e][s])captured_sources++;
      end
    end
    prediction_debug_o=prediction_counts_q;
    prediction_debug_o.pending=16'(pending_predictions);
    debug_o=counters_q;
    debug_o.pending_routes=16'(pending_routes);
    debug_o.captured_sources=16'(captured_sources);
  end

  always_comb begin : transition
    int physical,flat,source_index;
    logic ns,home;
    logic[1:0] replica;
    logic[BANK_BITS-1:0] bank;
    logic[ROW_BITS-1:0] row;
    logic[ENTRY_BITS-1:0] entry_index;
    int reads[2][2][BANKS],remote_launches[2],reserved_remote[2];
    int predicted_port;
    prediction_event_t promise;
    logic predicted_owner;
    logic active,same_owner,owner_match,remote;
    logic eligible[ENTRIES][3],bypass[ENTRIES][3],speculative[ENTRIES][3];
    logic value_launched;
    logic[63:0] candidate_value[ENTRIES][3];
    route_event_t selected;
    ns=0;physical=0;home=0;bank=0;row=0;flat=0;
    entry_index=0;source_index=0;replica=0;
    active=0;same_owner=0;owner_match=0;remote=0;selected='0;
    counters_d=counters_q;prediction_counts_d=prediction_counts_q;
    predicted_port=-1;promise='0;predicted_owner=0;value_launched=0;
    counters_d.cycles=counters_q.cycles+1;
    write_ok='0;

    for(int h=0;h<SCALABLE_CLUSTERS;h++)begin
      remote_launches[h]=0;reserved_remote[h]=0;
      for(int n=0;n<2;n++)for(int b=0;b<BANKS;b++)reads[h][n][b]=0;
    end

    for(int w=0;w<SCALABLE_WRITE_PORTS;w++)begin
      write_event_o[w]='0;
      if(rst_ni&&write_i[w].valid&&int'(write_i[w].physical)<REGS&&
         (write_i[w].fp||write_i[w].physical!=0))begin
        ns=write_i[w].fp;physical=int'(write_i[w].physical);
        write_ok[w]=owner_i[ns][physical].valid&&
                    owner_i[ns][physical].token==write_i[w].token&&
                    owner_i[ns][physical].cluster==write_i[w].cluster;
        if(write_ok[w])begin
          write_event_o[w].valid=1;
          write_event_o[w].fp=write_i[w].fp;
          write_event_o[w].cycle=counters_q.cycles;
          write_event_o[w].token=write_i[w].token;
          write_event_o[w].physical=write_i[w].physical;
          write_event_o[w].bank=8'(physical%BANKS);
          write_event_o[w].cluster=write_i[w].cluster;
          write_event_o[w].replicas='1;
          write_event_o[w].value=write_i[w].value;
          counters_d.durable_writes++;
          counters_d.replica_writes+=64'(SCALABLE_REPLICAS);
        end
      end
    end

    for(int e=0;e<ENTRIES;e++)begin
      consumer_d[e]=consumer_q[e];captured_d[e]=captured_q[e];
      operand_d[e]=operand_q[e];
      active=rst_ni&&consumer_i[e].valid&&!killed(consumer_i[e].token);
      same_owner=active&&consumer_q[e].valid&&consumer_q[e].token==consumer_i[e].token;
      for(int s=0;s<3;s++)begin
        launch_event_o[e][s]='0;arrival_event_o[e][s]='0;
        cancel_event_o[e][s]='0;wait_event_o[e][s]='0;
        route_d[e][s]=route_q[e][s];prediction_d[e][s]=prediction_q[e][s];
        prediction_o[e][s]='0;prediction_cancel_o[e][s]='0;
        eligible[e][s]=0;bypass[e][s]=0;speculative[e][s]=0;candidate_value[e][s]=0;
        value_route_d[e][s]=value_route_q[e][s];value_owner_d[e][s]=value_owner_q[e][s];
        value_use_o[e][s]='0;
      end

      if(!same_owner)begin
        if(rst_ni&&consumer_q[e].valid)for(int s=0;s<3;s++)if(route_q[e][s].valid)begin
          cancel_event_o[e][s]=route_q[e][s];
          cancel_event_o[e][s].cycle=counters_q.cycles;
          counters_d.cancellations++;
        end
        for(int s=0;s<3;s++)if(prediction_q[e][s].valid)begin
          prediction_cancel_o[e][s]=prediction_q[e][s];
          prediction_cancel_o[e][s].route.cycle=counters_q.cycles;
          prediction_cancel_o[e][s].reason=PREDICT_KILLED;
          prediction_counts_d.cancelled++;
        end
        for(int s=0;s<3;s++)prediction_d[e][s]='0;
        consumer_d[e]='0;captured_d[e]='0;operand_d[e]='0;
        for(int s=0;s<3;s++)begin
          route_d[e][s]='0;value_route_d[e][s]=0;value_owner_d[e][s]='0;
        end
        if(active)begin
          consumer_d[e]=consumer_i[e];
          for(int s=0;s<3;s++)begin
            if(!consumer_i[e].source[s].used)captured_d[e][s]=1;
            else if(!consumer_i[e].source[s].fp&&consumer_i[e].source[s].physical==0)begin
              captured_d[e][s]=1;
              arrival_event_o[e][s]=route_description(consumer_i[e],s,ROUTE_CONSTANT,0,0,counters_q.cycles);
              counters_d.constant_captures++;
            end
          end
        end
      end else begin
        for(int s=0;s<3;s++)begin
          if(prediction_q[e][s].valid)begin
            promise=prediction_q[e][s];predicted_port=int'(promise.port_id);
            physical=int'(promise.route.physical);ns=promise.route.fp;
            predicted_owner=physical<REGS&&owner_i[ns][physical].valid&&
              owner_i[ns][physical].token==promise.route.generation&&
              owner_i[ns][physical].cluster==promise.route.home;
            if(counters_q.cycles==promise.result_cycle)begin
              prediction_d[e][s]='0;
              if(predicted_owner&&producer_result_i[predicted_port].valid&&
                 producer_result_i[predicted_port].token==promise.route.generation&&
                 !producer_result_i[predicted_port].fault)begin
                selected=promise.route;selected.cycle=counters_q.cycles;
                selected.value=producer_result_i[predicted_port].value;
                launch_event_o[e][s]=selected;route_d[e][s]=selected;
                prediction_counts_d.fulfilled++;counters_d.bypass_launches++;
                if(mode_i==MODE_CLUSTERED&&selected.home!=selected.cluster)begin
                  remote_launches[int'(selected.home)]++;counters_d.remote_launches++;
                end else counters_d.local_launches++;
              end else begin
                prediction_cancel_o[e][s]=promise;
                prediction_cancel_o[e][s].route.cycle=counters_q.cycles;
                prediction_cancel_o[e][s].reason=!predicted_owner?PREDICT_OWNER:
                  (producer_result_i[predicted_port].valid&&producer_result_i[predicted_port].token==promise.route.generation&&
                   producer_result_i[predicted_port].fault?PREDICT_FAULT:PREDICT_MISSING);
                prediction_counts_d.cancelled++;
              end
            end
          end else if(route_q[e][s].valid)begin
            if(route_q[e][s].due_cycle==counters_q.cycles)begin
              arrival_event_o[e][s]=route_q[e][s];
              arrival_event_o[e][s].cycle=counters_q.cycles;
              captured_d[e][s]=1;operand_d[e][s]=route_q[e][s].value;
              route_d[e][s]='0;counters_d.arrivals++;
              if(value_route_q[e][s])begin
                value_use_o[e][s].valid=1;value_use_o[e][s].owner=value_owner_q[e][s];
                value_use_o[e][s].consumer_token=consumer_q[e].token;
                value_use_o[e][s].source_index=2'(s);value_use_o[e][s].value=route_q[e][s].value;
              end
              value_route_d[e][s]=0;value_owner_d[e][s]='0;
            end
          end else if(!captured_q[e][s]&&consumer_q[e].source[s].used)begin
            ns=consumer_q[e].source[s].fp;
            physical=int'(consumer_q[e].source[s].physical);
            home=consumer_q[e].source[s].home;
            bank=BANK_BITS'(physical%BANKS);row=ROW_BITS'(physical/BANKS);
            owner_match=0;
            if(physical<REGS)owner_match=owner_i[ns][physical].valid&&
              owner_i[ns][physical].token==consumer_q[e].source[s].generation&&
              owner_i[ns][physical].cluster==consumer_q[e].source[s].home;
            if(owner_match)begin
              for(int w=0;w<2;w++)if(write_ok[w]&&write_i[w].fp==consumer_q[e].source[s].fp&&
                write_i[w].physical==consumer_q[e].source[s].physical&&
                write_i[w].token==consumer_q[e].source[s].generation)begin
                eligible[e][s]=1;bypass[e][s]=1;candidate_value[e][s]=write_i[w].value;
              end
              if(!bypass[e][s]&&!owner_i[ns][physical].busy&&
                 generation_q[home][0][ns][bank][row]==consumer_q[e].source[s].generation)begin
                eligible[e][s]=1;candidate_value[e][s]=value_q[home][0][ns][bank][row];
              end
              // CPU15_MUTATION_ANCHOR_SPECULATIVE_ROUTE: real source delivery,
              // never fabricated completion or durable register write.
              if(!eligible[e][s]&&value_offer_i.valid&&mode_i==MODE_CENTRAL&&!ns&&
                 owner_i[ns][physical].busy&&value_offer_i.owner.physical==8'(physical)&&
                 value_offer_i.owner.token==consumer_q[e].source[s].generation&&
                 value_offer_i.owner.generation==consumer_q[e].source[s].generation&&
                 consumer_q[e].token>value_offer_i.owner.token)begin
                eligible[e][s]=1;speculative[e][s]=1;candidate_value[e][s]=value_offer_i.value;
              end
            end
            if(!eligible[e][s])begin
              wait_event_o[e][s]=wait_description(consumer_q[e],s,WAIT_OWNER);
              counters_d.owner_waits++;
            end
          end
        end
      end
    end

    // Rotate the first requester every cycle, not only after a winning bank.
    // A persistent eligible requester is first within REQUESTS cycles. This
    // prevents a busy low-numbered bank from starving another remote bank.
    for(int offset=0;offset<REQUESTS;offset++)begin
      flat=(int'(priority_q)+offset)%REQUESTS;
      entry_index=ENTRY_BITS'(flat/3);source_index=flat%3;
      if(eligible[entry_index][source_index])begin
        ns=consumer_q[entry_index].source[source_index].fp;
        physical=int'(consumer_q[entry_index].source[source_index].physical);
        home=consumer_q[entry_index].source[source_index].home;
        bank=BANK_BITS'(physical%BANKS);row=ROW_BITS'(physical/BANKS);
        remote=mode_i==MODE_CLUSTERED&&consumer_q[entry_index].cluster!=consumer_q[entry_index].source[source_index].home;
        if(speculative[entry_index][source_index]&&value_launched)begin
          wait_event_o[entry_index][source_index]=wait_description(consumer_q[entry_index],source_index,WAIT_BANK);
        end else if(remote&&remote_launches[home]>=int'(remote_port_limit_i))begin
          wait_event_o[entry_index][source_index]=wait_description(consumer_q[entry_index],source_index,WAIT_REMOTE);
          counters_d.remote_waits++;
        end else if(!bypass[entry_index][source_index]&&!speculative[entry_index][source_index]&&mode_i!=MODE_CENTRAL&&
                    reads[home][ns][bank]>=int'(read_port_limit_i))begin
          wait_event_o[entry_index][source_index]=wait_description(consumer_q[entry_index],source_index,WAIT_BANK);
          counters_d.bank_waits++;
        end else begin
          replica=mode_i==MODE_CENTRAL?2'd0:2'(reads[home][ns][bank]);
          if(speculative[entry_index][source_index])begin
            selected=route_description(consumer_q[entry_index],source_index,ROUTE_VALUE_PREDICTION,
              candidate_value[entry_index][source_index],0,counters_q.cycles+64'(local_latency_i));
            value_route_d[entry_index][source_index]=1;
            value_owner_d[entry_index][source_index]=value_offer_i.owner;value_launched=1;
          end else if(bypass[entry_index][source_index])begin
            selected=route_description(consumer_q[entry_index],source_index,ROUTE_BYPASS,
                     candidate_value[entry_index][source_index],0,
                     counters_q.cycles+64'(remote?remote_latency_i:local_latency_i));
            counters_d.bypass_launches++;
          end else begin
            selected=route_description(consumer_q[entry_index],source_index,ROUTE_PRF,
                     value_q[home][replica[0]][ns][bank][row],replica,
                     counters_q.cycles+64'(remote?remote_latency_i:local_latency_i));
            reads[home][ns][bank]++;counters_d.prf_reads++;
          end
          if(remote)begin remote_launches[home]++;counters_d.remote_launches++;end
          else counters_d.local_launches++;
          launch_event_o[entry_index][source_index]=selected;
          route_d[entry_index][source_index]=selected;
        end
      end
    end
    // Predict only accepted single-cycle integer ALU producers. A load, MDU,
    // serial operation, unaccepted request or uncertain completion cannot wake
    // a source. Register busy state remains governed by durable writeback.
    for(int offset=0;offset<REQUESTS;offset++)begin
      flat=(int'(priority_q)+offset)%REQUESTS;
      entry_index=ENTRY_BITS'(flat/3);source_index=flat%3;
      if(predictive_enable_i&&rst_ni&&consumer_i[entry_index].valid&&
         consumer_q[entry_index].valid&&consumer_i[entry_index]==consumer_q[entry_index]&&
         !killed(consumer_q[entry_index].token)&&!captured_q[entry_index][source_index]&&
         consumer_q[entry_index].source[source_index].used&&
         !route_q[entry_index][source_index].valid&&!route_d[entry_index][source_index].valid&&
         !prediction_q[entry_index][source_index].valid)begin
        physical=int'(consumer_q[entry_index].source[source_index].physical);
        ns=consumer_q[entry_index].source[source_index].fp;
        home=consumer_q[entry_index].source[source_index].home;
        remote=mode_i==MODE_CLUSTERED&&home!=consumer_q[entry_index].cluster;
        predicted_port=-1;
        for(int p=0;p<2;p++)if(producer_accept_i[p]&&producer_i[p].valid&&
          producer_i[p].uop.kind==OP_ALU&&producer_i[p].token==consumer_q[entry_index].source[source_index].generation)
          predicted_port=p;
        if(predicted_port>=0&&physical<REGS&&owner_i[ns][physical].valid&&owner_i[ns][physical].busy&&
           owner_i[ns][physical].token==consumer_q[entry_index].source[source_index].generation&&
           owner_i[ns][physical].cluster==home&&
           (!remote||(prediction_epoch_q==0&&reserved_remote[home]<int'(remote_port_limit_i))))begin
          promise='0;promise.valid=1;promise.port_id=3'(predicted_port);
          promise.result_cycle=counters_q.cycles+1;
          promise.route=route_description(consumer_q[entry_index],source_index,ROUTE_BYPASS,0,0,
            counters_q.cycles+1+64'(remote?remote_latency_i:local_latency_i));
          prediction_o[entry_index][source_index]=promise;
          prediction_d[entry_index][source_index]=promise;
          prediction_counts_d.reserved++;
          if(remote)reserved_remote[home]++;
        end
      end
    end
  end

  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      counters_q<='0;priority_q<=0;configuration_seen_q<=0;configuration_q<='0;
      prediction_counts_q<='0;prediction_epoch_q<=0;
      for(int e=0;e<ENTRIES;e++)begin
        consumer_q[e]<='0;captured_q[e]<='0;operand_q[e]<='0;
        for(int s=0;s<3;s++)begin
          route_q[e][s]<='0;prediction_q[e][s]<='0;value_route_q[e][s]<=0;value_owner_q[e][s]<='0;
        end
      end
      for(int h=0;h<2;h++)for(int r=0;r<2;r++)for(int n=0;n<2;n++)
        for(int b=0;b<BANKS;b++)for(int row=0;row<ROWS;row++)begin
          value_q[h][r][n][b][row]<=0;generation_q[h][r][n][b][row]<=0;
        end
    end else begin
      counters_q<=counters_d;priority_q<=(priority_q+1)%REQUESTS;
      prediction_counts_q<=prediction_counts_d;
      prediction_epoch_q<=prediction_epoch_q==REQUESTS?0:prediction_epoch_q+1;
      configuration_seen_q<=1;configuration_q<=configuration;
      for(int e=0;e<ENTRIES;e++)begin
        consumer_q[e]<=consumer_d[e];captured_q[e]<=captured_d[e];operand_q[e]<=operand_d[e];
        for(int s=0;s<3;s++)begin
          route_q[e][s]<=route_d[e][s];prediction_q[e][s]<=prediction_d[e][s];
          value_route_q[e][s]<=value_route_d[e][s];value_owner_q[e][s]<=value_owner_d[e][s];
        end
      end
      for(int w=0;w<2;w++)if(write_ok[w])for(int replica=0;replica<2;replica++)begin
        value_q[write_i[w].cluster][replica][write_i[w].fp][int'(write_i[w].physical)%BANKS][int'(write_i[w].physical)/BANKS]<=write_i[w].value;
        generation_q[write_i[w].cluster][replica][write_i[w].fp][int'(write_i[w].physical)%BANKS][int'(write_i[w].physical)/BANKS]<=write_i[w].token;
      end
      // Restore the actual architectural image into both physical replicas.
      // The backend simultaneously flushes speculative names; owner generations
      // of committed physical registers remain unchanged.
      if(restore_i)for(int n=0;n<2;n++)for(int p=0;p<REGS;p++)
        if(restore_mask_i[n][p])for(int h=0;h<2;h++)for(int r=0;r<2;r++)begin
          value_q[h][r][n][p%BANKS][p/BANKS]<=restore_value_i[n][p];
          generation_q[h][r][n][p%BANKS][p/BANKS]<=owner_i[n][p].token;
        end
    end
  end

  initial begin
    assert(ENTRIES>=1&&ENTRIES<=32&&REGS>=1&&REGS<=256&&BANKS>=1&&BANKS<=256)
      else $fatal(1,"CPU14_FABRIC_PARAMETERS");
  end
  always_ff @(posedge clk_i)if(rst_ni)begin : invariants
    if(restore_i)assert(flush_i&&!write_i[0].valid&&!write_i[1].valid)
      else $fatal(1,"CPU15_RA_RESTORE_WRITE_BOUNDARY");
    assert(prediction_counts_q.reserved==prediction_counts_q.fulfilled+prediction_counts_q.cancelled+64'(prediction_debug_o.pending))
      else $fatal(1,"CPU14_PREDICTION_CONSERVATION");
    for(int e=0;e<ENTRIES;e++)for(int s=0;s<3;s++)if(prediction_q[e][s].valid)begin
      assert(!captured_q[e][s]&&!route_q[e][s].valid&&consumer_q[e].valid&&
             prediction_q[e][s].route.consumer_token==consumer_q[e].token&&
             prediction_q[e][s].result_cycle==counters_q.cycles&&prediction_q[e][s].port_id<2)
        else $fatal(1,"CPU14_PREDICTION_OWNERSHIP");
    end
    assert(mode_i<=MODE_CLUSTERED&&read_port_limit_i>=1&&read_port_limit_i<=2&&
           remote_port_limit_i>=1&&remote_port_limit_i<=2&&local_latency_i>=1&&remote_latency_i>=1)
      else $fatal(1,"CPU14_FABRIC_CONFIGURATION");
    if(configuration_seen_q)assert(configuration_q==configuration)
      else $fatal(1,"CPU14_FABRIC_CONFIGURATION_CHANGED");
    for(int w=0;w<2;w++)if(write_i[w].valid)begin
      assert(write_ok[w])else $fatal(1,"CPU14_FABRIC_WRITE_OWNER");
      if(mode_i!=MODE_CLUSTERED)assert(write_i[w].cluster==0)
        else $fatal(1,"CPU14_FABRIC_WRITE_HOME");
    end
    if(write_i[0].valid&&write_i[1].valid)
      assert(write_i[0].fp!=write_i[1].fp||write_i[0].physical!=write_i[1].physical)
        else $fatal(1,"CPU14_FABRIC_DUPLICATE_WRITE");
    for(int e=0;e<ENTRIES;e++)begin
      if(consumer_i[e].valid&&mode_i!=MODE_CLUSTERED)assert(consumer_i[e].cluster==0)
        else $fatal(1,"CPU14_FABRIC_CONSUMER_HOME");
      if(consumer_q[e].valid&&consumer_i[e].valid&&consumer_q[e].token==consumer_i[e].token)
        assert(consumer_q[e]==consumer_i[e])else $fatal(1,"CPU14_FABRIC_DESCRIPTOR_CHANGED");
      for(int s=0;s<3;s++)begin
        if(consumer_i[e].valid&&consumer_i[e].source[s].used)begin
          assert(int'(consumer_i[e].source[s].physical)<REGS)else $fatal(1,"CPU14_FABRIC_SOURCE_RANGE");
          if(mode_i!=MODE_CLUSTERED)assert(consumer_i[e].source[s].home==0)
            else $fatal(1,"CPU14_FABRIC_SOURCE_HOME");
        end
        if(value_route_q[e][s])begin
          assert(route_q[e][s].valid&&route_q[e][s].kind==ROUTE_VALUE_PREDICTION&&
            value_owner_q[e][s].generation==route_q[e][s].generation&&
            value_owner_q[e][s].physical==route_q[e][s].physical&&
            value_owner_q[e][s].token<consumer_q[e].token)
            else $fatal(1,"CPU15_SPECULATIVE_ROUTE_OWNER");
        end
        if(route_q[e][s].valid)begin
          assert(consumer_q[e].valid&&!captured_q[e][s]&&
                 route_q[e][s].consumer_token==consumer_q[e].token&&route_q[e][s].due_cycle>=counters_q.cycles)
            else $fatal(1,"CPU14_FABRIC_ROUTE_OWNERSHIP");
        end
      end
    end
    for(int h=0;h<2;h++)for(int n=0;n<2;n++)for(int b=0;b<BANKS;b++)for(int row=0;row<ROWS;row++)
      assert(value_q[h][0][n][b][row]==value_q[h][1][n][b][row]&&
             generation_q[h][0][n][b][row]==generation_q[h][1][n][b][row])
        else $fatal(1,"CPU14_FABRIC_REPLICA_DIVERGENCE");
  end
endmodule
