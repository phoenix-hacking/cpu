`timescale 1ns/1ps
// Independent dynamic-version ledger and externally timed execution units.
// This unit campaign checks scheduling/value ownership, not FP arithmetic.
module cpu09_backend_unit_tb #(parameter int ENTRIES=8);
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  localparam int MAX_RECORDS=2048;
  logic clk,rst;
  initial begin clk=0;forever #5 clk=~clk;end
  logic[1:0] dispatch_valid,dispatch_ready;
  uop_t dispatch[2];
  logic[FU_COUNT-1:0] issue_ready,result_ready;
  issue_t issue_bus[FU_COUNT];
  result_t result_bus[FU_COUNT];
  logic commit_ready=1,flush=0,redirect,empty;
  logic[63:0] redirect_pc,x[32],f[32];
  retire_t retire0,retire1;
  allocation_t allocated[2];
  backend_debug_t debug_state;
  cpu09_backend #(.ENTRIES(ENTRIES)) dut(
    .clk_i(clk),.rst_ni(rst),.dispatch_valid_i(dispatch_valid),.dispatch_i(dispatch),
    .dispatch_ready_o(dispatch_ready),.issue_ready_i(issue_ready),.issue_o(issue_bus),
    .result_i(result_bus),.result_ready_o(result_ready),.commit_ready_i(commit_ready),.flush_i(flush),
    .retire0_o(retire0),.retire1_o(retire1),.redirect_valid_o(redirect),.redirect_pc_o(redirect_pc),
    .empty_o(empty),.x_o(x),.f_o(f),.allocation_o(allocated),.debug_o(debug_state));

  typedef struct packed {
    logic valid,issued,completed,killed,committed;
    logic[63:0] token;
    uop_t uop;
    logic[2:0] ready;
    logic[2:0][63:0] operands,source_token;
    result_t expected;
  } record_t;
  typedef struct packed {
    logic busy;
    int unsigned remaining,grants_waited;
    int signed physical_slot;
    issue_t request;
    result_t response;
  } job_t;
  record_t records[MAX_RECORDS];
  int active[$];
  int used;
  job_t jobs[FU_COUNT];
  logic[63:0] ref_x[32],ref_f[32],ref_mem[256],unit_mem[256];
  logic[63:0] expected_order,next_pc;
  int latency_override[longint unsigned];
  int unsigned rng,seed;
  logic random_stalls=0,random_commit=0,hold_results=0;
  logic[FU_COUNT-1:0] enable_issue='1;
  string mutation="",phase="startup";
  logic stale_mutation_pending=0;
  logic[63:0] stale_mutation_value;
  int mutation_count=0;
  int last_allocations;
  logic last_redirect;
  logic[63:0] last_redirect_pc;
  longint unsigned checks=0,cycles=0,allocations=0,issues=0,broadcasts=0,retirements=0;
  longint unsigned redirects=0,stale_responses=0,stale_reuses=0,held_requests=0,result_stalls=0;
  longint unsigned integer_versions=0,fp_versions=0,conditional_clears=0,dual_dispatches=0,dual_retires=0;
  longint unsigned same_cycle_sources=0,completed_sources=0,retiring_sources=0,maximum_fanout=0;
  longint unsigned serial_requests=0,mmio_requests=0,fp_requests=0,traps=0,resets=0,full_stalls=0;
  longint unsigned maximum_contenders=0,scenarios=0,wrap_observations=0,source_checks=0;
  longint unsigned maximum_occupancy=0,out_of_order_observed=0;
  logic[11:0] scenario_mask='0;
  logic[63:0] accepted_result_token;
  retire_t retired_this_cycle[2];

  task automatic require(input logic condition,input string detail);
    checks++;
    if(!condition)$fatal(1,"CPU09_UNIT %s phase=%s cycle=%0d entries=%0d",detail,phase,cycles,ENTRIES);
  endtask
  function automatic int unsigned random_word();
    rng^=rng<<13;rng^=rng>>17;rng^=rng<<5;
    return rng;
  endfunction
  function automatic int record_index(input logic[63:0] token);
    for(int k=0;k<used;k++)if(records[k].valid&&records[k].token==token)return k;
    return -1;
  endfunction
  function automatic int active_position(input int id);
    for(int k=0;k<active.size();k++)if(active[k]==id)return k;
    return -1;
  endfunction
  function automatic int newest_writer(input logic fp,input logic[4:0] regno);
    if(!fp&&regno==0)return -1;
    for(int k=active.size()-1;k>=0;k--)
      if(records[active[k]].uop.destination_valid&&
         records[active[k]].uop.destination_fp==fp&&records[active[k]].uop.destination==regno)
        return active[k];
    return -1;
  endfunction
  function automatic logic[63:0] load_reference(input logic[63:0] address);
    logic[63:0] value;
    value=ref_mem[address[10:3]];
    for(int k=0;k<active.size();k++)
      if(records[active[k]].expected.mem_valid&&records[active[k]].expected.mem_write&&
         !records[active[k]].expected.fault&&records[active[k]].expected.mem_addr==address)
        value=records[active[k]].expected.mem_wdata;
    return value;
  endfunction
  function automatic logic[63:0] immediate_i(input logic[31:0] insn);
    return {{52{insn[31]}},insn[31:20]};
  endfunction
  function automatic logic[63:0] serial_address(input uop_t u,input logic[2:0][63:0] a);
    if(u.insn[6:0]==7'h23)return a[0]+{{52{u.insn[31]}},u.insn[31:25],u.insn[11:7]};
    return a[0]+immediate_i(u.insn);
  endfunction
  function automatic result_t calculate(input uop_t u,input logic[2:0][63:0] a,
      input logic[63:0] token,input logic[63:0] memory_value);
    result_t r;
    logic[63:0] jump_offset;
    r='0;r.valid=1;r.token=token;r.next_pc=u.pc+64'(u.length);jump_offset=0;
    if(u.fault)begin
      r.fault=1;r.cause=u.cause;r.tval=u.tval;r.interrupt_taken=u.interrupt_taken;r.next_pc=u.pc;
    end else if(u.insn==32'hfe000053)begin r.fault=1;r.cause=2;r.tval={32'b0,u.raw};end
    else case(u.kind)
      OP_ALU:case(u.insn[6:0])
        7'h13:r.value=a[0]+immediate_i(u.insn);
        7'h37:r.value={{32{u.insn[31]}},u.insn[31:12],12'b0};
        7'h33:r.value=u.insn[30]?a[0]-a[1]:a[0]+a[1];
        default:r.value=a[0]^a[1]^a[2];
      endcase
      OP_MDU:begin
        if(u.insn[14:12]==5)r.value=a[1]==0?64'hffffffffffffffff:a[0]/a[1];
        else r.value=a[0]*a[1];
      end
      OP_FP:begin
        // Opaque deterministic FU values exercise typed forwarding and flags.
        // Numerical F/D execution belongs to the independent core/FP suites.
        r.value=(a[0]^{a[1][46:0],a[1][63:47]}^a[2])+64'h13579bdf02468ace;
        r.flags=u.insn[24:20];
      end
      OP_CONTROL:begin
        jump_offset={{43{u.insn[31]}},u.insn[31],u.insn[19:12],u.insn[20],u.insn[30:21],1'b0};
        r.value=u.pc+64'(u.length);r.next_pc=u.pc+jump_offset;
      end
      OP_SERIAL:begin
        if(u.insn[6:0] inside {7'h03,7'h23})begin
          r.mem_valid=1;r.mem_write=u.insn[6:0]==7'h23;r.mem_addr=serial_address(u,a);r.mem_mask=8'hff;
          if(r.mem_write)begin r.mem_wdata=a[1];r.value=0;end
          else begin r.mem_rdata=memory_value;r.value=memory_value;end
        end else begin r.value=64'hc5a0000000000000|u.pc;r.serial_flush=u.serializing;end
      end
      default:;
    endcase
    return r;
  endfunction
  function automatic retire_t expected_retirement(input record_t record,input logic[63:0] order_id);
    retire_t e;
    e='0;e.valid=1;e.order=order_id;e.pc=record.uop.pc;e.next_pc=record.expected.next_pc;
    e.insn=record.uop.raw;e.length=record.uop.length;e.privilege=record.uop.privilege;
    e.rd=record.uop.destination;e.fd=record.uop.destination;
    e.trap=record.expected.fault;e.interrupt_taken=record.expected.interrupt_taken;
    e.cause=record.expected.cause;e.tval=record.expected.tval;
    if(!e.trap)begin
      e.rd_write=record.uop.destination_valid&&!record.uop.destination_fp&&record.uop.destination!=0;
      e.fp_write=record.uop.destination_valid&&record.uop.destination_fp;
      e.rd_data=record.expected.value;e.fd_data=record.expected.value;e.fflags=record.expected.flags;
      e.mem_valid=record.expected.mem_valid;e.mem_write=record.expected.mem_write;
      e.mem_addr=record.expected.mem_addr;e.mem_rdata=record.expected.mem_rdata;
      e.mem_wdata=record.expected.mem_wdata;e.mem_mask=record.expected.mem_mask;
    end
    return e;
  endfunction
  function automatic int latency(input issue_t request,input int unit_number);
    if(latency_override.exists(request.uop.pc))return latency_override[request.uop.pc];
    case(unit_number)
      FU_ALU0,FU_ALU1:return 1+int'(random_word()%3);
      FU_MDU:return 15+int'(random_word()%17);
      FU_FP:return 3+int'(random_word()%6);
      default:return 8+int'(random_word()%11);
    endcase
  endfunction
  task automatic discard_younger(input int keep_position);
    int id;
    while(active.size()>keep_position+1)begin
      id=active.pop_back();records[id].killed=1;
    end
  endtask

  // Keep the BFM/ledger in one clocked process. Calling a large timing task
  // from every scenario needlessly duplicates generated simulation code.
  initial begin : monitor_and_units
    int id,pos,popped,producer,new_id,slot,accepted,contenders,fanout;
    logic expected_redirect,full_recovery,normal_result,retire_matches;
    logic[63:0] expected_redirect_pc,address;
    issue_t observed;
    retire_t observed_retire,wanted_retire;
    record_t fresh;
    forever begin
    @(negedge clk);
    if(rst)begin
    if(random_commit)commit_ready=(random_word()%5)!=0;
    for(int p=0;p<FU_COUNT;p++)begin
      issue_ready[p]=enable_issue[p]&&!jobs[p].busy&&(!random_stalls||(random_word()%4)!=0);
      result_bus[p]='0;
      if(jobs[p].busy&&jobs[p].remaining==0&&!hold_results)result_bus[p]=jobs[p].response;
    end
    // Observe stable pre-edge offers. Process the ledger before the active
    // edge, then compare committed DUT state after its nonblocking updates.
    #1;
    cycles++;last_allocations=0;last_redirect=redirect;last_redirect_pc=redirect_pc;
    expected_redirect=0;expected_redirect_pc=0;full_recovery=flush;
    accepted_result_token=0;retired_this_cycle[0]=retire0;retired_this_cycle[1]=retire1;
    if(dispatch_valid[0]&&!dispatch_ready[0]&&active.size()==ENTRIES)full_stalls++;
    require(!allocated[1].valid||allocated[0].valid,"allocation prefix");
    require(!retire1.valid||retire0.valid,"retirement prefix");
    if(retire1.valid)dual_retires++;
    for(int lane=0;lane<2;lane++)begin
      observed_retire=lane==0?retire0:retire1;
      if(observed_retire.valid)begin
        require(commit_ready&&!flush,"retired while blocked");
        require(active.size()!=0,"retired with no active instruction");
        id=active[0];require(records[id].completed,"retired incomplete instruction");
        wanted_retire=expected_retirement(records[id],expected_order);
        if(mutation=="stale_value"&&stale_mutation_pending&&observed_retire.rd_write)begin
          observed_retire.rd_data=stale_mutation_value;stale_mutation_pending=0;mutation_count++;
        end
        retire_matches=observed_retire===wanted_retire;
        if(!retire_matches&&mutation=="stale_value"&&mutation_count!=0)
          $fatal(1,"CPU09_STALE_VALUE stale producer changed a reused entry's retirement");
        if(!retire_matches)begin
          $display("retire actual=%p expected=%p token=%0d",observed_retire,wanted_retire,records[id].token);
          require(0,"architectural retirement differs from independent version ledger");
        end
        checks++;expected_order++;retirements++;
        if(records[id].uop.destination_valid)begin
          producer=newest_writer(records[id].uop.destination_fp,records[id].uop.destination);
          if(producer>=0&&producer!=id)conditional_clears++;
        end
        if(observed_retire.trap)begin traps++;full_recovery=1;end
        else begin
          if(observed_retire.rd_write)ref_x[observed_retire.rd]=wanted_retire.rd_data;
          if(observed_retire.fp_write)ref_f[observed_retire.fd]=wanted_retire.fd_data;
          if(observed_retire.mem_valid&&observed_retire.mem_write)
            ref_mem[observed_retire.mem_addr[10:3]]=wanted_retire.mem_wdata;
        end
        if(records[id].expected.serial_flush)full_recovery=1;
        if(observed_retire.trap||records[id].expected.serial_flush)begin
          expected_redirect=1;expected_redirect_pc=wanted_retire.next_pc;
        end
        records[id].committed=1;popped=active.pop_front();
        require(popped==id,"retirement queue order");
      end
    end
    if(full_recovery)discard_younger(-1);

    accepted=0;contenders=0;
    for(int p=0;p<FU_COUNT;p++)if(result_bus[p].valid)contenders++;
    if(64'(contenders)>maximum_contenders)maximum_contenders=64'(contenders);
    for(int p=0;p<FU_COUNT;p++)begin
      if(result_bus[p].valid&&result_ready[p])begin
        accepted++;broadcasts++;accepted_result_token=result_bus[p].token;
        id=record_index(result_bus[p].token);pos=id<0?-1:active_position(id);
        normal_result=pos>=0&&!records[id].completed;
        if(normal_result)begin
          require(records[id].issued,"completion without accepted request");
          require(result_bus[p]===records[id].expected,"FU response/value ownership");
          records[id].completed=1;
          if(pos>0)begin
            for(int k=0;k<pos;k++)if(!records[active[k]].completed)begin out_of_order_observed++;break;end
          end
          fanout=0;
          if(!result_bus[p].fault)begin
            for(int k=0;k<active.size();k++)for(int s=0;s<3;s++)
              if(!records[active[k]].ready[s]&&records[active[k]].source_token[s]==result_bus[p].token)begin
                records[active[k]].ready[s]=1;fanout++;
              end
          end
          if(64'(fanout)>maximum_fanout)maximum_fanout=64'(fanout);
          if(records[id].uop.kind==OP_CONTROL&&!result_bus[p].fault&&
             records[id].expected.next_pc!=records[id].uop.predicted_pc)begin
            require(!expected_redirect,"multiple incompatible redirects");
            expected_redirect=1;expected_redirect_pc=records[id].expected.next_pc;
            discard_younger(pos);
          end
        end else begin
          stale_responses++;
          slot=jobs[p].physical_slot;
          if(slot>=0&&dut.rob_q[slot].valid&&dut.rob_q[slot].token!=result_bus[p].token)begin
            stale_reuses++;
            // Keep the replacement owner incomplete so its done bit cannot
            // mask a missing lifetime comparison at the result-bus boundary.
            require(dut.rob_q[slot].accepted&&!dut.rob_q[slot].done,
              "reused owner must be accepted and incomplete at stale response");
            $display("CPU09_SLOT_REUSE old_token=%0d slot=%0d new_token=%0d accepted=%0d completed=%0d",
              result_bus[p].token,slot,dut.rob_q[slot].token,dut.rob_q[slot].accepted,dut.rob_q[slot].done);
            if(mutation=="stale_value")begin
              stale_mutation_pending=1;stale_mutation_value=result_bus[p].value;
            end
          end
        end
        jobs[p].busy=0;
      end else if(result_bus[p].valid)begin
        result_stalls++;
        if(|result_ready)jobs[p].grants_waited++;
        require(jobs[p].grants_waited<FU_COUNT,"result arbitration starved a held response");
      end
    end
    require(accepted<=1,"more than one accepted common-bus result");
    require(redirect==expected_redirect,"unexpected or missing recovery");
    if(expected_redirect)begin
      require(redirect_pc==expected_redirect_pc,"recovery target mismatch");redirects++;
      require(allocated[0].valid==0&&allocated[1].valid==0,"dispatch during recovery");
    end

    // Check every offered payload, including cycles in which a unit is busy.
    for(int p=0;p<FU_COUNT;p++)begin
      if(issue_bus[p].valid)begin
        observed=issue_bus[p];id=record_index(observed.token);pos=id<0?-1:active_position(id);
        require(pos>=0,"offered killed/unknown producer");
        require(!records[id].issued&&!records[id].completed,"duplicate issue offer");
        require(observed.uop===records[id].uop,"issue instruction identity");
        require(&records[id].ready,"issued before its true producers completed");
        if(mutation=="map_clear"&&mutation_count==0&&records[id].source_token[0]!=0&&integer_versions!=0)begin
          observed.source_token[0]=0;mutation_count++;
        end
        for(int s=0;s<3;s++)begin
          source_checks++;
          if(observed.source_token[s]!==records[id].source_token[s])
            $fatal(1,"CPU09_MAP_CLEAR source lost its captured youngest-older producer identity");
          require(observed.operand[s]===records[id].operands[s],"source value differs from independent dynamic version");
        end
        case(p)
          FU_ALU0,FU_ALU1:require(observed.uop.kind inside {OP_ALU,OP_CONTROL},"ALU capability");
          FU_MDU:require(observed.uop.kind==OP_MDU,"MDU capability");
          FU_FP:require(observed.uop.kind==OP_FP,"FP capability");
          FU_SERIAL:begin require(observed.uop.kind==OP_SERIAL&&pos==0,"speculative memory/MMIO/CSR request");end
          default:require(0,"unknown unit");
        endcase
        if(issue_ready[p])begin
          require(!jobs[p].busy,"execution unit ownership collision");
          records[id].issued=1;issues++;jobs[p]='0;jobs[p].busy=1;
          jobs[p].request=issue_bus[p];jobs[p].remaining=32'(latency(issue_bus[p],p));
          jobs[p].physical_slot=-1;
          for(int k=0;k<ENTRIES;k++)if(dut.rob_q[k].valid&&dut.rob_q[k].token==observed.token)jobs[p].physical_slot=k;
          address=serial_address(observed.uop,observed.operand);
          jobs[p].response=calculate(observed.uop,observed.operand,observed.token,unit_mem[address[10:3]]);
          if(p==FU_SERIAL)begin
            serial_requests++;
            if(address>=64'h20000000)mmio_requests++;
            if(jobs[p].response.mem_valid&&jobs[p].response.mem_write&&!jobs[p].response.fault)
              unit_mem[address[10:3]]=jobs[p].response.mem_wdata;
          end
          if(p==FU_FP)fp_requests++;
        end else held_requests++;
      end
    end

    for(int lane=0;lane<2;lane++)begin
      require(allocated[lane].valid==(dispatch_valid[lane]&&dispatch_ready[lane]),"dispatch handshake observation");
      if(allocated[lane].valid)begin
        require(used<MAX_RECORDS,"unit ledger capacity");
        require(allocated[lane].uop===dispatch[lane],"allocated instruction changed");
        require(allocated[lane].token!=0&&record_index(allocated[lane].token)<0,"reused live/history token");
        fresh='0;fresh.valid=1;fresh.token=allocated[lane].token;fresh.uop=dispatch[lane];fresh.ready='1;
        for(int s=0;s<3;s++)begin
          if(dispatch[lane].source_used[s])begin
            producer=newest_writer(dispatch[lane].source_fp[s],dispatch[lane].source_reg[s]);
            if(producer>=0)begin
              fresh.operands[s]=records[producer].expected.value;fresh.source_token[s]=records[producer].token;
              fresh.ready[s]=records[producer].completed&&!records[producer].expected.fault;
              if(records[producer].token==accepted_result_token)same_cycle_sources++;
              else if(records[producer].completed)completed_sources++;
            end else begin
              fresh.operands[s]=dispatch[lane].source_fp[s]?ref_f[dispatch[lane].source_reg[s]]:ref_x[dispatch[lane].source_reg[s]];
              for(int k=0;k<2;k++)if(retired_this_cycle[k].valid&&!retired_this_cycle[k].trap&&
                ((dispatch[lane].source_fp[s]&&retired_this_cycle[k].fp_write&&retired_this_cycle[k].fd==dispatch[lane].source_reg[s])||
                 (!dispatch[lane].source_fp[s]&&retired_this_cycle[k].rd_write&&retired_this_cycle[k].rd==dispatch[lane].source_reg[s])))retiring_sources++;
            end
          end
          require(allocated[lane].source_token[s]==fresh.source_token[s],"rename captured wrong youngest-older producer");
        end
        address=serial_address(dispatch[lane],fresh.operands);
        fresh.expected=calculate(dispatch[lane],fresh.operands,fresh.token,load_reference(address));
        fresh.completed=dispatch[lane].fault;
        if(dispatch[lane].destination_valid)begin
          producer=newest_writer(dispatch[lane].destination_fp,dispatch[lane].destination);
          if(producer>=0)begin
            if(dispatch[lane].destination_fp)fp_versions++;else integer_versions++;
          end
        end
        new_id=used;records[new_id]=fresh;used++;active.push_back(new_id);
        allocations++;last_allocations++;
        if(used%ENTRIES==0)wrap_observations++;
      end
    end
    if(last_allocations==2)dual_dispatches++;
    if(64'(active.size())>maximum_occupancy)maximum_occupancy=64'(active.size());
    require(active.size()<=ENTRIES,"more architectural owners than ROB capacity");
    for(int p=0;p<FU_COUNT;p++)if(jobs[p].busy&&jobs[p].remaining!=0)jobs[p].remaining--;
    @(posedge clk);#1;
    require(empty==(active.size()==0),"empty indicator disagrees with live dynamic instructions");
    require(int'(debug_state.occupancy)==active.size(),"occupancy disagrees with version ledger");
    for(int k=0;k<32;k++)begin
      if(x[k]!==ref_x[k])$display("CPU09_RF_DIAG r=%0d actual=%h expected=%h retire0=%p retire1=%p commit_ready=%b head=%0d count=%0d",k,x[k],ref_x[k],retired_this_cycle[0],retired_this_cycle[1],commit_ready,dut.head_q,dut.count_q);
      require(x[k]===ref_x[k],"architectural integer state changed outside ordered commit");
      require(f[k]===ref_f[k],"architectural FP state changed outside ordered commit");
    end
    end
    end
  end

  task automatic tick;
    @(posedge clk);#2;
  endtask

  task automatic cold_reset;
    dispatch_valid=0;commit_ready=1;flush=0;random_commit=0;random_stalls=0;hold_results=0;enable_issue='1;
    issue_ready=0;for(int p=0;p<FU_COUNT;p++)result_bus[p]='0;
    // The scenario task resumes after the previous positive edge. Assert
    // reset here, before the monitor's next negative-edge enable sample.
    rst=0;
    repeat(3)@(posedge clk);
    #2;
    active.delete();latency_override.delete();used=0;expected_order=0;next_pc=64'h80000000;
    for(int k=0;k<MAX_RECORDS;k++)records[k]='0;
    for(int k=0;k<32;k++)begin ref_x[k]=0;ref_f[k]=0;end
    for(int k=0;k<256;k++)begin
      ref_mem[k]=64'h6a00000000000000|64'(k);unit_mem[k]=ref_mem[k];
    end
    for(int p=0;p<FU_COUNT;p++)jobs[p]='0;
    stale_mutation_pending=0;rst=1;resets++;
    tick();
  endtask
  function automatic uop_t base_uop(input op_kind_t kind,input logic[4:0] rd);
    uop_t u;
    u='0;u.pc=next_pc;next_pc+=4;u.predicted_pc=u.pc+4;u.length=4;u.privilege=PRIV_M;
    u.kind=kind;u.destination_valid=1;u.destination=rd;
    return u;
  endfunction
  function automatic uop_t addi(input logic[4:0] rd,rs,input int value);
    uop_t u;
    u=base_uop(OP_ALU,rd);u.insn={12'(value),rs,3'b000,rd,7'h13};u.raw=u.insn;
    u.source_used[0]=1;u.source_reg[0]=rs;return u;
  endfunction
  function automatic uop_t upper(input logic[4:0] rd,input logic[19:0] value);
    uop_t u;
    u=base_uop(OP_ALU,rd);u.insn={value,rd,7'h37};u.raw=u.insn;return u;
  endfunction
  function automatic uop_t addreg(input logic[4:0] rd,a,b,input logic subtract=0);
    uop_t u;
    u=base_uop(OP_ALU,rd);u.insn={subtract?7'h20:7'h00,b,a,3'b000,rd,7'h33};u.raw=u.insn;
    u.source_used=3'b011;u.source_reg[0]=a;u.source_reg[1]=b;return u;
  endfunction
  function automatic uop_t multiply(input logic[4:0] rd,a,b,input logic divide=0);
    uop_t u;
    u=base_uop(OP_MDU,rd);u.insn={7'h01,b,a,divide?3'd5:3'd0,rd,7'h33};u.raw=u.insn;
    u.source_used=3'b011;u.source_reg[0]=a;u.source_reg[1]=b;return u;
  endfunction
  function automatic uop_t floating(input logic[4:0] rd,a,b,c,input logic[4:0] flags=1);
    uop_t u;
    u=base_uop(OP_FP,rd);u.insn={7'b0,flags,a,3'b000,rd,7'h53};u.raw=u.insn;
    u.destination_fp=1;u.source_used='1;u.source_fp='1;u.fp_dirty=1;
    u.source_reg[0]=a;u.source_reg[1]=b;u.source_reg[2]=c;return u;
  endfunction
  function automatic uop_t memory_uop(input logic store,input logic[4:0] rd_or_data,input int offset=0);
    uop_t u;
    u=base_uop(OP_SERIAL,store?5'b0:rd_or_data);u.destination_valid=!store;
    u.source_used[0]=1;u.source_reg[0]=31;
    if(store)begin
      u.insn={7'(offset>>5),rd_or_data,5'd31,3'b011,5'(offset),7'h23};
      u.source_used[1]=1;u.source_reg[1]=rd_or_data;
    end else u.insn={12'(offset),5'd31,3'b011,rd_or_data,7'h03};
    u.raw=u.insn;return u;
  endfunction
  function automatic uop_t jump(input int offset);
    uop_t u;
    logic[20:0] imm;
    u=base_uop(OP_CONTROL,0);u.destination_valid=0;imm=21'(offset);
    u.insn={imm[20],imm[10:1],imm[11],imm[19:12],5'd0,7'h6f};u.raw=u.insn;return u;
  endfunction
  task automatic send_pair(input uop_t first,input uop_t second,input logic two=1);
    int pending,guard;
    dispatch[0]=first;dispatch[1]=second;pending=two?2:1;dispatch_valid=two?2'b11:2'b01;guard=0;
    while(pending!=0)begin
      tick();guard++;
      require(guard<4000,"dispatch watchdog");
      if(last_redirect)pending=0;
      else begin
        pending-=last_allocations;
        if(last_allocations==1&&pending==1)dispatch[0]=dispatch[1];
      end
      dispatch_valid=pending==2?2'b11:(pending==1?2'b01:2'b00);
    end
  endtask
  task automatic send_one(input uop_t instruction);
    uop_t unused;
    unused='0;send_pair(instruction,unused,0);
  endtask
  function automatic logic jobs_live();
    for(int p=0;p<FU_COUNT;p++)if(jobs[p].busy)return 1;
    return 0;
  endfunction
  task automatic drain;
    int guard;
    dispatch_valid=0;guard=0;
    while(active.size()!=0||jobs_live())begin tick();guard++;require(guard<6000,"drain watchdog");end
    repeat(2)tick();
  endtask
  task automatic wait_redirect(input logic[63:0] wanted);
    int guard;
    guard=0;dispatch_valid=0;
    do begin tick();guard++;require(guard<1000,"redirect watchdog");end while(!last_redirect);
    require(last_redirect_pc==wanted,"directed branch target");
  endtask
  task automatic wait_due(input logic[63:0] pc);
    int guard;
    logic due;
    guard=0;
    do begin
      due=0;for(int p=0;p<FU_COUNT;p++)if(jobs[p].busy&&jobs[p].request.uop.pc==pc&&jobs[p].remaining==0)due=1;
      if(!due)begin tick();guard++;require(guard<1000,"completion timing watchdog");end
    end while(!due);
  endtask
  task automatic initialize_integer;
    uop_t a,b;
    a=addi(1,0,6);b=addi(2,0,7);send_pair(a,b);
    a=addi(3,0,4);b=addi(4,0,10);send_pair(a,b);
    send_one(upper(31,20'h20000));drain();
  endtask
  task automatic scenario_done(input int number);
    scenario_mask[number-1]=1;scenarios++;
  endtask

  initial begin : campaign
    uop_t a,b,c,d,e;
    logic[63:0] t1,t2,before_count;
    int busy_count;
    rst=0;dispatch_valid=0;dispatch[0]='0;dispatch[1]='0;issue_ready=0;
    for(int p=0;p<FU_COUNT;p++)begin jobs[p]='0;result_bus[p]='0;end
    seed=1;void'($value$plusargs("SEED=%d",seed));rng=seed==0?1:seed;
    void'($value$plusargs("MUTATION=%s",mutation));

    phase="V001 repeated writers and true consumers";cold_reset();initialize_integer();
    a=multiply(5,1,2);b=addreg(6,5,3);c=addi(5,0,99);d=addreg(7,5,4,1);
    latency_override[a.pc]=40;send_pair(a,b);send_pair(c,d);drain();
    require(x[5]==99&&x[6]==46&&x[7]==89,"two-version graph final values");
    require(integer_versions!=0&&conditional_clears!=0,"multiple writers and conditional map clear observed");
    scenario_done(1);scenario_done(3);

    phase="V002 exact broadcast/completion/retirement dispatch";cold_reset();commit_ready=0;
    a=addi(1,0,11);latency_override[a.pc]=6;send_one(a);wait_due(a.pc);
    send_one(addreg(2,1,1));send_one(addreg(3,1,0));commit_ready=1;send_one(addreg(4,1,0));drain();
    require(x[2]==22&&x[3]==11&&x[4]==11,"dispatch timing values");
    require(same_cycle_sources!=0&&completed_sources!=0&&retiring_sources!=0,"all three source timing paths observed");
    scenario_done(2);

    phase="V004 one result wakes multiple tagged operands";cold_reset();initialize_integer();
    a=multiply(8,1,2);latency_override[a.pc]=40;b=addreg(9,8,8);send_pair(a,b);
    c=addreg(10,8,0);d=addreg(11,8,8);send_pair(c,d);drain();
    require(x[9]==84&&x[10]==42&&x[11]==84&&maximum_fanout>=5,"tagged broadcast fanout");scenario_done(4);

    phase="V005 simultaneous heterogeneous result contention";cold_reset();initialize_integer();hold_results=1;
    a=memory_uop(0,12);b=multiply(13,1,2);c=floating(0,0,0,0,5);d=addi(14,0,77);
    send_pair(a,b);send_pair(c,d);
    busy_count=0;
    for(int guard=0;guard<200;guard++)begin
      tick();busy_count=0;for(int p=0;p<FU_COUNT;p++)if(jobs[p].busy&&jobs[p].remaining==0)busy_count++;
      if(busy_count==4)break;
    end
    require(busy_count==4,"four independently completed units accumulated");hold_results=0;drain();
    require(maximum_contenders>=4&&result_stalls>=6,"common result bus retained losers");scenario_done(5);

    phase="V006 queue full and circular reuse";cold_reset();commit_ready=0;enable_issue=0;
    for(int k=0;k<ENTRIES;k++)send_one(addi(5'(k+1),0,k+1));
    a=addi(20,0,55);dispatch[0]=a;dispatch_valid=1;
    repeat(5)begin tick();require(last_allocations==0,"full ROB accepted an extra instruction");end
    dispatch_valid=0;commit_ready=1;enable_issue='1;drain();
    random_stalls=1;random_commit=1;
    for(int k=0;k<240;k++)begin
      case(random_word()%8)
        0:a=multiply(5'(1+random_word()%12),5'(random_word()%12),5'(random_word()%12),1);
        1:a=floating(5'(random_word()%8),5'(random_word()%8),5'(random_word()%8),5'(random_word()%8),5'(random_word()));
        default:a=addi(5'(random_word()%13),5'(random_word()%13),int'(random_word()%257)-128);
      endcase
      b=addreg(5'(random_word()%13),5'(random_word()%13),5'(random_word()%13),1'(random_word()));
      send_pair(a,b);
    end
    random_commit=0;commit_ready=1;drain();
    require(full_stalls>=5&&wrap_observations>30&&maximum_occupancy==64'(ENTRIES),"full/wrap observations");scenario_done(6);

    phase="V007 prefix admission and zero/FP namespace";cold_reset();commit_ready=0;enable_issue=0;
    for(int k=0;k<ENTRIES-1;k++)send_one(addi(5'(k+1),0,k+1));
    a=addi(20,0,33);b=addi(21,0,44);dispatch[0]=a;dispatch[1]=b;dispatch_valid=3;tick();
    require(last_allocations==1,"one free entry accepted exactly one lane");
    dispatch[0]=b;dispatch_valid=1;tick();require(last_allocations==0,"unaccepted lane remained blocked");
    commit_ready=1;enable_issue='1;
    do begin tick();end while(last_allocations==0);dispatch_valid=0;drain();
    a=addi(0,0,123);b=addi(2,0,5);send_pair(a,b);
    c=floating(0,0,0,0,1);d=floating(1,0,0,0,2);send_pair(c,d);
    a=floating(0,0,1,0,3);b=floating(2,0,0,1,4);send_pair(a,b);drain();
    require(x[0]==0&&x[2]==5&&f[0]!=0&&f[1]!=f[0],"integer zero versus writable FP zero");scenario_done(7);

    phase="V008 nested redirects preserve older speculative names";cold_reset();initialize_integer();
    a=multiply(8,1,2);b=jump(128);c=jump(64);d=memory_uop(1,1);
    latency_override[a.pc]=100;latency_override[b.pc]=55;latency_override[c.pc]=8;
    t1=b.pc+128;t2=c.pc+64;send_pair(a,b);send_pair(c,d);wait_redirect(t2);
    next_pc=t2;send_one(addi(6,0,33));wait_redirect(t1);
    next_pc=t1;send_one(addi(7,8,4));drain();
    require(x[8]==42&&x[6]==0&&x[7]==46,"nested surviving producer reconstruction");
    require(unit_mem[0]==64'h6a00000000000000,"wrong-path store never issued");scenario_done(8);

    phase="V009 stale completion after exact ROB-slot reuse";cold_reset();initialize_integer();
    a=jump(64);b=multiply(9,1,2);latency_override[a.pc]=8;latency_override[b.pc]=90;
    t1=a.pc+64;send_pair(a,b);wait_redirect(t1);
    while(active.size()!=0)tick();commit_ready=0;next_pc=t1;
    c=addi(9,0,99);latency_override[c.pc]=140;send_one(c);
    before_count=stale_reuses;
    for(int guard=0;guard<300&&stale_reuses==before_count;guard++)tick();
    require(stale_reuses>before_count,"late response reached an index with a different live owner");
    commit_ready=1;drain();require(x[9]==99,"old completion could not corrupt reused slot");scenario_done(9);

    phase="V010 precise younger exception and suppressed store";cold_reset();initialize_integer();
    a=multiply(5,1,2);latency_override[a.pc]=70;b=addi(6,0,99);
    c=floating(5,0,0,0);c.insn=32'hfe000053;c.raw=c.insn;d=memory_uop(1,6);
    send_pair(a,b);send_pair(c,d);drain();
    require(x[5]==42&&x[6]==99&&f[5]==0&&unit_mem[0]==64'h6a00000000000000,"oldest fault architectural boundary");
    a=base_uop(OP_ALU,7);a.fault=1;a.cause=12;a.tval=a.pc;a.raw=0;a.insn=0;a.length=0;
    b=addi(8,0,55);send_pair(a,b);drain();require(x[7]==0&&x[8]==0,"prefetch fault discarded younger write");scenario_done(10);

    phase="V011 conservative memory and device serialization";cold_reset();initialize_integer();
    a=multiply(5,1,2);latency_override[a.pc]=50;b=memory_uop(1,1);c=memory_uop(0,6);d=addi(7,0,88);
    send_pair(a,b);send_pair(c,d);drain();
    require(x[5]==42&&x[6]==6&&x[7]==88&&unit_mem[0]==6,"ordered store/load/device effect");
    a=base_uop(OP_SERIAL,9);a.insn=32'h001094f3;a.raw=a.insn;a.serializing=1;send_one(a);
    b=addi(10,9,1);dispatch[0]=b;dispatch_valid=1;before_count=allocations;
    while(!last_redirect)begin tick();require(last_allocations==0,"context-changing serial barrier admitted younger work");end
    dispatch_valid=0;require(allocations==before_count,"serializing boundary held dispatch");
    next_pc=a.pc+4;send_one(addi(10,9,1));drain();require(x[10]==x[9]+1,"post-CSR source state");
    require(mmio_requests!=0,"uncached device address exercised");scenario_done(11);

    phase="V012 joint reset at ownership phases";cold_reset();enable_issue=0;
    a=addi(5,0,1);b=addi(5,0,2);send_pair(a,b);repeat(3)tick();cold_reset();
    initialize_integer();a=multiply(5,1,2);latency_override[a.pc]=90;b=addi(5,0,99);send_pair(a,b);
    repeat(8)tick();cold_reset();hold_results=1;
    a=addi(5,0,71);b=floating(0,0,0,0);send_pair(a,b);repeat(12)tick();cold_reset();
    commit_ready=0;send_pair(addi(5,0,71),addi(6,0,23));repeat(12)tick();cold_reset();
    send_pair(addi(5,0,71),addi(6,5,2));drain();require(x[5]==71&&x[6]==73,"fresh execution after joint reset");scenario_done(12);

    phase="external flush with live responses";initialize_integer();
    a=multiply(7,1,2);latency_override[a.pc]=60;send_one(a);repeat(6)tick();flush=1;tick();flush=0;
    send_one(addi(7,0,123));drain();require(x[7]==123,"full speculative flush preserved only committed state");

    require(scenario_mask==12'hfff,"all twelve named scenario families executed");
    require(dual_dispatches!=0&&dual_retires!=0&&stale_reuses!=0&&out_of_order_observed!=0,"nonvacuous scheduling evidence");
    require(fp_versions!=0&&held_requests!=0&&serial_requests!=0&&traps>=2,"namespace/held/serial/fault evidence");
    require(mutation==""||mutation_count!=0,"requested checker negative was not exercised");
    if(mutation!="")$fatal(1,"CPU09_NEGATIVE_SURVIVED");
    $display("CPU09_UNIT_PASS entries=%0d seed=%0d scenarios=%0d checks=%0d allocations=%0d issues=%0d broadcasts=%0d retirements=%0d redirects=%0d stale=%0d stale_reuses=%0d dual_dispatch=%0d dual_retire=%0d fanout=%0d contenders=%0d source_checks=%0d broadcast_sources=%0d completed_sources=%0d retiring_sources=%0d integer_versions=%0d fp_versions=%0d conditional_clears=%0d full_stalls=%0d wraps=%0d held=%0d result_stalls=%0d serial=%0d mmio=%0d fp=%0d traps=%0d resets=%0d ooo=%0d",ENTRIES,seed,scenarios,checks,allocations,issues,broadcasts,retirements,redirects,stale_responses,stale_reuses,dual_dispatches,dual_retires,maximum_fanout,maximum_contenders,source_checks,same_cycle_sources,completed_sources,retiring_sources,integer_versions,fp_versions,conditional_clears,full_stalls,wrap_observations,held_requests,result_stalls,serial_requests,mmio_requests,fp_requests,traps,resets,out_of_order_observed);
    $finish;
  end
  initial begin #2000000;$fatal(1,"CPU09_UNIT_TIMEOUT");end
endmodule
