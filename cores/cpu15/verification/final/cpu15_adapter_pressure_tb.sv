`timescale 1ns/1ps
`default_nettype none
// Actual production adapter under an explicit finite provider service contract.
// The scoreboard observes public handshakes and owns every accepted obligation.
module cpu15_adapter_pressure_tb #(parameter int EXP_SLOTS=2);
  import cpu05_pkg::*;
  import cpu15_integration_pkg::*;
  import cpu15_runahead_system_pkg::*;
  localparam int TOTAL=EXP_SLOTS+2,CELLS=12;
  logic clk_i=0,rst_ni=0,explore_enable_i=1,cancel_explore_i=0;
  logic [63:0] epoch_i,coherence_version_i;
  logic core_valid_i=0,core_ready_o,core_response_valid_o,core_response_ready_i;
  mem_req_t core_request_i,mem_request_o,core_pending_request_o;
  mem_rsp_t core_response_o,mem_response_i;
  logic engine_valid_i=0,engine_ready_o,engine_instruction_i=0;
  logic [279:0] engine_context_i,engine_response_context_o;
  logic [63:0] engine_sequence_i,engine_address_i,engine_response_sequence_o,engine_response_data_o;
  logic engine_response_valid_o,engine_response_ready_i,engine_response_instruction_o,engine_response_error_o;
  logic mem_valid_o,mem_ready_i,mem_response_valid_i,mem_response_ready_o;
  logic core_pending_o,core_sent_o,prefetch_fill_valid_o;
  request_owner_t core_pending_owner_o;
  logic [63:0] prefetch_fill_address_o,prefetch_fill_data_o,prefetch_fill_version_o;
  logic [15:0] occupancy_o,exploration_occupancy_o;
  transport_event_t admission_o,send_o,response_o;
  cpu15_policy_adapter #(.EXP_SLOTS(EXP_SLOTS)) dut(.policy_domain_i(16'b0),.*);

  typedef struct packed {
    bit live,sent,killed;
    bit [1:0] kind;
    request_owner_t owner;
    mem_req_t request;
    bit [63:0] version;
  } obligation_t;
  typedef struct packed {
    mem_rsp_t response;
    longint unsigned eligible;
  } provider_t;
  obligation_t obligations[TOTAL];
  provider_t provider[$];
  int seed=1,cell_id,pressure,with_cancel,policy,prefill;
  int ready_period,consumer_period,response_delay,service_bound;
  bit service,held_request,held_response,hit[CELLS];
  mem_req_t previous_request;
  mem_rsp_t previous_response;
  longint unsigned cycles,checks,admissions,sends,returns,fills,canceled;
  longint unsigned blocked_demands,stable_requests,stable_responses,full_core_admits,full_fetch_admits;
  longint unsigned core_serial,service_start,demand_latency,max_demand_latency;
  int core_admits,fetch_admits,data_admits,core_returns,case_sends,case_returns,case_fills,case_canceled;
  int completed;

  covergroup service_cg with function sample(int id);
    observed_service:coverpoint id {bins cells[]={[0:CELLS-1]};illegal_bins invalid=default;}
  endgroup
  service_cg coverage=new;

  function automatic void check(input bit good,input string id,input string detail);
    checks++;
    if(!good)$fatal(1,"%s slots=%0d cell=%0d cycle=%0d %s",id,EXP_SLOTS,cell_id,cycles,detail);
  endfunction

  task automatic tick;
    int count,exploration,index,admit_index,send_index;
    bit core_fire,engine_fire,physical_fire,response_fire,expected_killed;
    request_owner_t expected_owner;
    mem_req_t expected_request;
    mem_rsp_t expected_response;
    provider_t next_response;
    core_fire=0;engine_fire=0;physical_fire=0;response_fire=0;
    mem_ready_i=service&&((cycles+64'(seed))%64'(ready_period)==0);
    core_response_ready_i=((cycles+64'(seed))%64'(consumer_period)==0);
    engine_response_ready_i=((cycles+64'(seed)+1)%64'(consumer_period)==0);
    mem_response_valid_i=service&&provider.size()>0&&provider[0].eligible<=cycles;
    mem_response_i=mem_response_valid_i?provider[0].response:'0;
    coherence_version_i=epoch_i*10000+cycles;
    #2;
    if(rst_ni)begin
      count=0;exploration=0;
      for(int n=0;n<TOTAL;n++)if(obligations[n].live)begin count++;if(n>=2)exploration++;end
      check(occupancy_o==16'(count)&&exploration_occupancy_o==16'(exploration),
        "CPU15_AP_POPULATION","production occupancy differs from independent accepted obligations");
      check(core_pending_o==obligations[0].live&&core_sent_o==(obligations[0].live&&obligations[0].sent),
        "CPU15_AP_CORE_OWNER","ordinary pending/sent status differs from public request history");
      if(obligations[0].live)
        check(core_pending_owner_o==obligations[0].owner&&core_pending_request_o==obligations[0].request,
          "CPU15_AP_CORE_OWNER","live ordinary request was overwritten by waiting demand");
      if(held_request)begin
        check(mem_valid_o&&mem_request_o==previous_request,"CPU15_AP_STABILITY","physical request changed while its receiver stalled");
        stable_requests++;
      end
      if(held_response)begin
        check(mem_response_valid_i&&mem_response_i==previous_response,"CPU15_AP_PROVIDER","provider changed its held response");
        stable_responses++;
      end
      core_fire=core_valid_i&&core_ready_o;engine_fire=engine_valid_i&&engine_ready_o;
      check(admission_o.valid==(core_fire||engine_fire)&&!(core_fire&&engine_fire),
        "CPU15_AP_ADMISSION","local handshake and recorded admission disagree");
      if(core_valid_i&&obligations[0].live)begin
        check(!core_ready_o,"CPU15_AP_RESERVATION","second ordinary request reused a live trigger reservation");
        blocked_demands++;
      end
      if(cancel_explore_i)
        for(int n=1;n<TOTAL;n++)if(obligations[n].live)obligations[n].killed=1;

      // Capture physical transfers against owners that were accepted earlier.
      physical_fire=mem_valid_o&&mem_ready_i;send_index=int'(mem_request_o.id);
      check(send_o.valid==physical_fire,"CPU15_AP_SEND","send event differs from physical handshake");
      if(mem_valid_o)begin
        check(send_index<TOTAL&&obligations[send_index].live&&!obligations[send_index].sent,
          "CPU15_AP_SEND_OWNER","physical request lacks one unsent accepted owner");
        expected_request=obligations[send_index].request;expected_request.id=16'(send_index);
        check(mem_request_o==expected_request,"CPU15_AP_SEND_PAYLOAD","physical payload differs from its accepted local request");
      end
      if(physical_fire)begin
        check(send_o.owner==obligations[send_index].owner&&send_o.class_id==obligations[send_index].kind&&
          send_o.version==obligations[send_index].version&&send_o.killed==obligations[send_index].killed,
          "CPU15_AP_SEND_OWNER","sent request lost its full owner, version or cancellation state");
        obligations[send_index].sent=1;sends++;case_sends++;
      end

      index=int'(mem_response_i.id);response_fire=mem_response_valid_i&&mem_response_ready_o;
      check(response_o.valid==response_fire,"CPU15_AP_RESPONSE","response event differs from physical acceptance");
      check(core_response_valid_o==(mem_response_valid_i&&index==0)&&
        engine_response_valid_o==(mem_response_valid_i&&index!=0),
        "CPU15_AP_RESPONSE_CLASS","response was lost or delivered to the wrong class");
      if(mem_response_valid_i)begin
        check(index<TOTAL&&obligations[index].live&&obligations[index].sent,
          "CPU15_AP_PROVIDER","provider must respond only to a physically accepted live owner");
        check(mem_response_ready_o==(index==0?core_response_ready_i:engine_response_ready_i),
          "CPU15_AP_BACKPRESSURE","response acceptance ignored its actual destination readiness");
        if(index==0)begin
          expected_response=mem_response_i;expected_response.id=obligations[0].request.id;
          check(core_response_o==expected_response,"CPU15_AP_RESTORED_ID","ordinary response did not restore the accepted caller identity");
        end else begin
          check(engine_response_context_o==obligations[index].owner.parent&&
            engine_response_sequence_o==obligations[index].owner.serial&&
            engine_response_instruction_o==(index==1)&&engine_response_data_o==mem_response_i.rdata&&
            engine_response_error_o==mem_response_i.error,
            "CPU15_AP_ENGINE_RESPONSE","exploration response lost its complete owner or payload");
        end
      end
      expected_killed=mem_response_valid_i&&obligations[index].killed;
      check(prefetch_fill_valid_o==(response_fire&&index>=2&&!expected_killed&&!mem_response_i.error),
        "CPU15_AP_FILL_PERMISSION","canceled, erroneous or non-data response created a fill");
      if(prefetch_fill_valid_o)begin
        check(prefetch_fill_address_o==obligations[index].request.addr&&prefetch_fill_data_o==mem_response_i.rdata&&
          prefetch_fill_version_o==obligations[index].version,
          "CPU15_AP_FILL_PAYLOAD","fill lost its original request address or coherence version");
        fills++;case_fills++;
      end
      if(response_fire)begin
        check(response_o.owner==obligations[index].owner&&response_o.class_id==obligations[index].kind&&
          response_o.killed==expected_killed,"CPU15_AP_RESPONSE_OWNER","completion consumed the wrong full owner");
        if(index==0)begin
          core_returns++;
          if(core_returns==2)begin
            demand_latency=cycles-service_start;
            check(demand_latency<=64'(service_bound),"CPU15_AP_DEMAND_PROGRESS","waiting ordinary demand exceeded the explicit finite-provider bound");
            if(demand_latency>max_demand_latency)max_demand_latency=demand_latency;
          end
        end
        if(expected_killed)begin canceled++;case_canceled++;end
        obligations[index].live=0;obligations[index].sent=0;
        returns++;case_returns++;
      end

      if(admission_o.valid)begin
        admit_index=core_fire?0:(engine_instruction_i?1:-1);
        if(admit_index<0)for(int n=2;n<TOTAL;n++)if(!obligations[n].live&&admit_index<0)admit_index=n;
        check(admit_index>=0&&admit_index<TOTAL&&!obligations[admit_index].live,
          "CPU15_AP_RESERVATION","admission consumed another class or live reservation");
        expected_owner='0;expected_request='0;
        if(core_fire)begin
          expected_owner.parent.epoch=epoch_i;expected_owner.parent.token=core_serial;
          expected_owner.parent.generation=core_serial;expected_owner.parent.domain=16'hffff;
          expected_owner.parent.physical=8'hff;expected_owner.serial=core_serial;
          expected_request=core_request_i;core_serial++;core_admits++;
          if(exploration==EXP_SLOTS)full_core_admits++;
        end else begin
          expected_owner.parent=value_prediction_owner_t'(engine_context_i);expected_owner.serial=engine_sequence_i;
          expected_request.addr=engine_address_i;expected_request.size=3;expected_request.kind=MEM_READ;
          expected_request.instruction=engine_instruction_i;
          if(engine_instruction_i)begin fetch_admits++;if(exploration==EXP_SLOTS)full_fetch_admits++;end
          else data_admits++;
        end
        check(admission_o.owner==expected_owner&&admission_o.request.id==16'(admit_index)&&
          admission_o.class_id==2'(core_fire?0:(engine_instruction_i?1:2)),
          "CPU15_AP_ADMISSION_OWNER","admitted full owner or reservation class is incorrect");
        obligations[admit_index]='0;obligations[admit_index].live=1;
        obligations[admit_index].owner=expected_owner;obligations[admit_index].request=expected_request;
        obligations[admit_index].kind=admission_o.class_id;obligations[admit_index].version=coherence_version_i;
        expected_request.id=16'(admit_index);
        check(admission_o.request==expected_request&&admission_o.version==coherence_version_i,
          "CPU15_AP_ADMISSION_PAYLOAD","accepted local payload or version differs from the interface");
        admissions++;
      end
    end
    if(response_fire)void'(provider.pop_front());
    if(physical_fire)begin
      next_response='0;next_response.response.id=mem_request_o.id;
      next_response.response.rdata=mem_request_o.addr^64'h5a91_c3e7_712b_d689;
      next_response.eligible=cycles+64'(response_delay);provider.push_back(next_response);
    end
    held_request=rst_ni&&mem_valid_o&&!mem_ready_i;previous_request=mem_request_o;
    held_response=rst_ni&&mem_response_valid_i&&!mem_response_ready_o;previous_response=mem_response_i;
    clk_i=1;#2;clk_i=0;#1;cycles++;
  endtask

  task automatic run_case;
    int timeout,expected_transfers;
    value_prediction_owner_t parent;
    rst_ni=0;service=0;core_valid_i=0;engine_valid_i=0;cancel_explore_i=0;
    held_request=0;held_response=0;
    check(provider.size()==0,"CPU15_AP_DRAIN","cold reset would abandon a physical response");
    for(int n=0;n<TOTAL;n++)obligations[n]='0;
    core_serial=1;core_admits=0;fetch_admits=0;data_admits=0;core_returns=0;
    case_sends=0;case_returns=0;case_fills=0;case_canceled=0;
    epoch_i=64'h8d17_aa00_1234_0000+64'(cell_id);
    ready_period=policy==0?1:3;consumer_period=policy==0?1:3;response_delay=policy==0?1:5;
    // At most EXP_SLOTS+3 requests exist in this finite experiment, including
    // the waiting ordinary demand. The bound includes two holder edges per
    // send, bounded ready gaps, FIFO consumer stalls and final response delay.
    service_bound=4+(EXP_SLOTS+3)*(ready_period+2+consumer_period)+response_delay;
    parent='0;parent.epoch=epoch_i;parent.token=64'habcdef00+64'(cell_id);
    parent.generation=64'hfedcba98;parent.physical=8'h20;
    engine_context_i=parent;engine_sequence_i=1;engine_address_i=64'h8000_1000;
    core_request_i='0;tick();rst_ni=1;tick();
    prefill=pressure==0?0:(pressure==1?EXP_SLOTS-1:EXP_SLOTS);
    for(int n=0;n<prefill;n++)begin
      engine_valid_i=1;engine_instruction_i=0;engine_address_i=64'h8000_1000+64'(n)*8;
      timeout=0;
      while(data_admits<n+1&&timeout<4)begin tick();timeout++;end
      check(data_admits==n+1,"CPU15_AP_EXPLORATION_ADMISSION","free exploration reservation failed admission");
      engine_valid_i=0;engine_sequence_i++;
    end
    check(exploration_occupancy_o==16'(prefill),"CPU15_AP_PRESSURE","requested exploration pressure was not reached");
    core_request_i.kind=MEM_READ;core_request_i.addr=64'h8000_2000;core_request_i.size=3;core_request_i.id=16'h1234;
    core_valid_i=1;engine_valid_i=1;engine_instruction_i=1;engine_address_i=64'h8000_3000;
    timeout=0;
    while((core_admits<1||fetch_admits<1)&&timeout<3)begin
      tick();if(core_admits==1)core_valid_i=0;if(fetch_admits==1)engine_valid_i=0;timeout++;
    end
    check(core_admits==1&&fetch_admits==1&&occupancy_o==16'(prefill+2),
      "CPU15_AP_RESERVED_ADMISSION","full exploration prevented ordinary or instruction reservation admission");
    // This is a queued new ordinary demand, not a second live ordinary slot.
    core_valid_i=1;core_request_i.addr=64'h8000_2080;core_request_i.id=16'habcd;
    repeat(3)tick();
    check(core_admits==1&&core_returns==0,"CPU15_AP_RESERVATION","waiting ordinary demand replaced the original trigger");
    service=1;service_start=cycles;cancel_explore_i=with_cancel!=0;
    timeout=0;
    while((core_returns<2||occupancy_o!=0||provider.size()!=0)&&timeout<=service_bound+2)begin
      tick();if(core_admits==2)core_valid_i=0;timeout++;
      check(core_returns==2||cycles-service_start<=64'(service_bound),
        "CPU15_AP_DEMAND_PROGRESS","waiting ordinary demand exceeded the explicit finite-provider bound");
    end
    expected_transfers=prefill+3;
    check(core_admits==2&&core_returns==2&&case_sends==expected_transfers&&case_returns==expected_transfers&&
      occupancy_o==0&&provider.size()==0,"CPU15_AP_DRAIN","accepted finite obligations were lost or duplicated");
    check(case_fills==(with_cancel==0?prefill:0)&&case_canceled==(with_cancel!=0?prefill+1:0),
      "CPU15_AP_CANCEL","cancellation lost a response or permitted a speculative fill");
    check(!hit[cell_id],"CPU15_AP_PRODUCT","duplicated service product");
    hit[cell_id]=1;coverage.sample(cell_id);completed++;
    $display("CPU15_AP_CELL id=%0d slots=%0d pressure=%0d prefill=%0d cancel=%0d policy=%0d transfers=%0d fills=%0d canceled=%0d demand_latency=%0d bound=%0d",cell_id,EXP_SLOTS,pressure,prefill,with_cancel,policy,expected_transfers,case_fills,case_canceled,demand_latency,service_bound);
    cell_id++;
  endtask
  initial begin
    void'($value$plusargs("SEED=%d",seed));
    $display("CPU15_AP_BEGIN seed=%0d slots=%0d cells=%0d",seed,EXP_SLOTS,CELLS);
    ready_period=1;consumer_period=1;response_delay=1;
    for(pressure=0;pressure<3;pressure++)for(with_cancel=0;with_cancel<2;with_cancel++)for(policy=0;policy<2;policy++)run_case();
    for(int n=0;n<CELLS;n++)check(hit[n],"CPU15_AP_PRODUCT","missing finite service product");
    check(completed==CELLS&&full_core_admits>0&&full_fetch_admits>0&&blocked_demands>0&&stable_requests>0&&stable_responses>0,
      "CPU15_AP_OBSERVATIONS","required reservations, queued demand or backpressure were not exercised");
    $display("CPU15_AP_PASS seed=%0d slots=%0d cells=%0d checks=%0d cycles=%0d admissions=%0d sends=%0d responses=%0d fills=%0d canceled=%0d blocked_demands=%0d stable_requests=%0d stable_responses=%0d full_core_admits=%0d full_fetch_admits=%0d max_demand_latency=%0d",seed,EXP_SLOTS,completed,checks,cycles,admissions,sends,returns,fills,canceled,blocked_demands,stable_requests,stable_responses,full_core_admits,full_fetch_admits,max_demand_latency);
    $finish;
  end
endmodule
`default_nettype wire
