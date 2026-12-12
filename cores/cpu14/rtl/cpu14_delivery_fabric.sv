`timescale 1ns/1ps
module cpu14_delivery_fabric #(
  parameter int ENTRIES=16,REGS=48,BANKS=4
)(
  input logic clk_i,rst_ni,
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
  fabric_debug_t counters_q,counters_d;
  int unsigned priority_q;
  logic configuration_seen_q;
  logic[21:0] configuration_q,configuration;
  logic[1:0] write_ok;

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
    int pending_routes,captured_sources;
    pending_routes=0;captured_sources=0;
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
        if(consumer_q[e].source[s].used&&captured_q[e][s])captured_sources++;
      end
    end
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
    int reads[2][2][BANKS],remote_launches[2];
    logic active,same_owner,owner_match,remote;
    logic eligible[ENTRIES][3],bypass[ENTRIES][3];
    logic[63:0] candidate_value[ENTRIES][3];
    route_event_t selected;
    ns=0;physical=0;home=0;bank=0;row=0;flat=0;
    entry_index=0;source_index=0;replica=0;
    active=0;same_owner=0;owner_match=0;remote=0;selected='0;
    counters_d=counters_q;
    counters_d.cycles=counters_q.cycles+1;
    write_ok='0;

    for(int h=0;h<SCALABLE_CLUSTERS;h++)begin
      remote_launches[h]=0;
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
        route_d[e][s]=route_q[e][s];
        eligible[e][s]=0;bypass[e][s]=0;candidate_value[e][s]=0;
      end

      if(!same_owner)begin
        if(rst_ni&&consumer_q[e].valid)for(int s=0;s<3;s++)if(route_q[e][s].valid)begin
          cancel_event_o[e][s]=route_q[e][s];
          cancel_event_o[e][s].cycle=counters_q.cycles;
          counters_d.cancellations++;
        end
        consumer_d[e]='0;captured_d[e]='0;operand_d[e]='0;
        for(int s=0;s<3;s++)route_d[e][s]='0;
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
          if(route_q[e][s].valid)begin
            if(route_q[e][s].due_cycle==counters_q.cycles)begin
              arrival_event_o[e][s]=route_q[e][s];
              arrival_event_o[e][s].cycle=counters_q.cycles;
              captured_d[e][s]=1;operand_d[e][s]=route_q[e][s].value;
              route_d[e][s]='0;counters_d.arrivals++;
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
        if(remote&&remote_launches[home]>=int'(remote_port_limit_i))begin
          wait_event_o[entry_index][source_index]=wait_description(consumer_q[entry_index],source_index,WAIT_REMOTE);
          counters_d.remote_waits++;
        end else if(!bypass[entry_index][source_index]&&mode_i!=MODE_CENTRAL&&
                    reads[home][ns][bank]>=int'(read_port_limit_i))begin
          wait_event_o[entry_index][source_index]=wait_description(consumer_q[entry_index],source_index,WAIT_BANK);
          counters_d.bank_waits++;
        end else begin
          replica=mode_i==MODE_CENTRAL?2'd0:2'(reads[home][ns][bank]);
          if(bypass[entry_index][source_index])begin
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
  end

  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      counters_q<='0;priority_q<=0;configuration_seen_q<=0;configuration_q<='0;
      for(int e=0;e<ENTRIES;e++)begin
        consumer_q[e]<='0;captured_q[e]<='0;operand_q[e]<='0;
        for(int s=0;s<3;s++)route_q[e][s]<='0;
      end
      for(int h=0;h<2;h++)for(int r=0;r<2;r++)for(int n=0;n<2;n++)
        for(int b=0;b<BANKS;b++)for(int row=0;row<ROWS;row++)begin
          value_q[h][r][n][b][row]<=0;generation_q[h][r][n][b][row]<=0;
        end
    end else begin
      counters_q<=counters_d;priority_q<=(priority_q+1)%REQUESTS;
      configuration_seen_q<=1;configuration_q<=configuration;
      for(int e=0;e<ENTRIES;e++)begin
        consumer_q[e]<=consumer_d[e];captured_q[e]<=captured_d[e];operand_q[e]<=operand_d[e];
        for(int s=0;s<3;s++)route_q[e][s]<=route_d[e][s];
      end
      for(int w=0;w<2;w++)if(write_ok[w])for(int replica=0;replica<2;replica++)begin
        value_q[write_i[w].cluster][replica][write_i[w].fp][int'(write_i[w].physical)%BANKS][int'(write_i[w].physical)/BANKS]<=write_i[w].value;
        generation_q[write_i[w].cluster][replica][write_i[w].fp][int'(write_i[w].physical)%BANKS][int'(write_i[w].physical)/BANKS]<=write_i[w].token;
      end
    end
  end

`ifndef SYNTHESIS
  initial begin
    assert(ENTRIES>=1&&ENTRIES<=32&&REGS>=1&&REGS<=256&&BANKS>=1&&BANKS<=256)
      else $fatal(1,"CPU14_FABRIC_PARAMETERS");
  end
  always_ff @(posedge clk_i)if(rst_ni)begin : invariants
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
`endif
endmodule
