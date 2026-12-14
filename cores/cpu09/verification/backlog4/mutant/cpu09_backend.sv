`timescale 1ns/1ps
// Tomasulo teaching backend: speculative values live in the ROB. Architectural
// names map to lifetime-qualified ROB producers, not to physical registers.
module cpu09_backend #(
  parameter int ENTRIES=8
)(
  input logic clk_i,rst_ni,
  input logic[1:0] dispatch_valid_i,
  input cpu08_pkg::uop_t dispatch_i[2],
  output logic[1:0] dispatch_ready_o,
  input logic[cpu08_pkg::FU_COUNT-1:0] issue_ready_i,
  output cpu08_pkg::issue_t issue_o[cpu08_pkg::FU_COUNT],
  input cpu08_pkg::result_t result_i[cpu08_pkg::FU_COUNT],
  output logic[cpu08_pkg::FU_COUNT-1:0] result_ready_o,
  input logic commit_ready_i,flush_i,
  output cpu05_pkg::retire_t retire0_o,retire1_o,
  output logic redirect_valid_o,
  output logic[63:0] redirect_pc_o,
  output logic empty_o,
  output logic[63:0] x_o[32],f_o[32],
  output cpu08_pkg::allocation_t allocation_o[2],
  output cpu08_pkg::backend_debug_t debug_o
);
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  typedef struct packed {
    logic valid,scheduled,accepted,done;
    logic[63:0] token;
    uop_t uop;
    logic[2:0] ready;
    logic[2:0][63:0] operand,source_token;
    result_t result;
  } rob_entry_t;
  rob_entry_t rob_q[ENTRIES],rob_d[ENTRIES];
  issue_t held_q[FU_COUNT],held_d[FU_COUNT];
  logic[63:0] x_q[32],x_d[32],f_q[32],f_d[32];
  logic[63:0] xmap_q[32],xmap_d[32],fmap_q[32],fmap_d[32];
  logic[63:0] token_q,token_d,order_q,order_d;
  int unsigned head_q,head_d,tail_q,tail_d,count_q,count_d;
  int unsigned result_rr_q,result_rr_d;
  backend_debug_t stats_q,stats_d;

  function automatic int unsigned advance(input int unsigned pointer,input int unsigned amount);
    return (pointer+amount)%ENTRIES;
  endfunction
  function automatic logic compatible(input op_kind_t kind,input int unit_number);
    case(unit_number)
      FU_ALU0,FU_ALU1:return kind==OP_ALU||kind==OP_CONTROL;
      FU_MDU:return kind==OP_MDU;
      FU_FP:return kind==OP_FP;
      FU_SERIAL:return kind==OP_SERIAL;
      default:return 0;
    endcase
  endfunction

  always_comb begin : next_state
    int selected_result,owner,position,retire_count,valid_results,choice,slot;
    logic full_recovery,early_recovery,barrier,prefix,owner_accepted,older_incomplete;
    logic raw_wait;
    logic[63:0] producer;
    rob_entry_t fresh;
    selected_result=-1;owner=-1;position=-1;retire_count=0;valid_results=0;
    choice=-1;slot=0;full_recovery=flush_i;early_recovery=0;
    barrier=0;prefix=1;owner_accepted=0;older_incomplete=0;raw_wait=0;
    producer=0;fresh='0;
    head_d=head_q;tail_d=tail_q;count_d=count_q;
    token_d=token_q;order_d=order_q;result_rr_d=result_rr_q;
    stats_d=stats_q;stats_d.cycles=stats_q.cycles+1;
    retire0_o='0;retire1_o='0;redirect_valid_o=0;redirect_pc_o=0;
    result_ready_o='0;dispatch_ready_o='0;
    for(int k=0;k<ENTRIES;k++)rob_d[k]=rob_q[k];
    for(int k=0;k<FU_COUNT;k++)begin held_d[k]=held_q[k];issue_o[k]='0;end
    for(int k=0;k<32;k++)begin
      x_d[k]=x_q[k];f_d[k]=f_q[k];xmap_d[k]=xmap_q[k];fmap_d[k]=fmap_q[k];
      x_o[k]=x_q[k];f_o[k]=f_q[k];
    end
    for(int k=0;k<2;k++)allocation_o[k]='0;

    // Retirement observes only durable state from the preceding edge. A result
    // accepted this cycle becomes eligible on the next cycle, avoiding a hidden
    // combinational writeback-to-architectural-state path.
    if(!flush_i&&commit_ready_i&&count_q!=0&&rob_q[head_q].done)begin
      retire0_o=retirement(rob_q[head_q].uop,rob_q[head_q].result,order_q);
      retire_count=1;
      if(rob_q[head_q].result.fault||rob_q[head_q].result.serial_flush)begin
        full_recovery=1;redirect_valid_o=1;
        redirect_pc_o=rob_q[head_q].result.next_pc;
      end else if(rob_q[head_q].uop.kind!=OP_SERIAL&&count_q>1)begin
        slot=int'(advance(head_q,1));
        if(rob_q[slot].done&&!rob_q[slot].result.fault&&
           !rob_q[slot].result.serial_flush&&rob_q[slot].uop.kind!=OP_SERIAL)begin
          retire1_o=retirement(rob_q[slot].uop,rob_q[slot].result,order_q+1);
          retire_count=2;
        end
      end
    end
    for(int lane=0;lane<2;lane++)begin
      if(lane<retire_count)begin
        slot=int'(advance(head_q,lane));
        if(!rob_q[slot].result.fault&&rob_q[slot].uop.destination_valid)begin
          if(rob_q[slot].uop.destination_fp)begin
            f_d[rob_q[slot].uop.destination]=rob_q[slot].result.value;
            if(fmap_d[rob_q[slot].uop.destination]==rob_q[slot].token)
              fmap_d[rob_q[slot].uop.destination]=0;
          end else if(rob_q[slot].uop.destination!=0)begin
            x_d[rob_q[slot].uop.destination]=rob_q[slot].result.value;
            if(xmap_d[rob_q[slot].uop.destination]==rob_q[slot].token)
              xmap_d[rob_q[slot].uop.destination]=0;
          end
        end
        rob_d[slot]='0;
      end
    end
    if(retire_count!=0)begin
      head_d=advance(head_q,retire_count);count_d=count_q-32'(retire_count);
      order_d=order_q+64'(retire_count);
      stats_d.retired=stats_d.retired+64'(retire_count);
    end
    if(count_q!=0&&!rob_q[head_q].done)stats_d.head_waits=stats_d.head_waits+1;

    // One fair common result bus. A stale result is consumed and discarded so
    // a squashed producer cannot permanently block an execution unit.
    if(!full_recovery)begin
      for(int p=0;p<FU_COUNT;p++)begin
        if(result_i[p].valid)valid_results++;
        slot=int'((result_rr_q+32'(p))%FU_COUNT);
        if(selected_result<0&&result_i[slot].valid)selected_result=slot;
      end
      if(valid_results>1)stats_d.result_conflicts=stats_d.result_conflicts+1;
      if(selected_result>=0)begin
        result_ready_o[selected_result]=1;
        result_rr_d=32'((selected_result+1)%FU_COUNT);
        for(int age=0;age<ENTRIES;age++)begin
          slot=int'(advance(head_d,age));
          if(age<int'(count_d)&&rob_d[slot].valid&&
             rob_d[slot].token==result_i[selected_result].token)begin
            owner=slot;position=age;
          end
        end
        if(owner>=0)begin
          owner_accepted=rob_d[owner].accepted;
          // A zero-latency external unit is legal if the matching request is
          // accepted at this edge. Normal integrated units return later.
          for(int p=0;p<FU_COUNT;p++)
            if(held_q[p].valid&&held_q[p].token==rob_d[owner].token&&issue_ready_i[p])
              owner_accepted=1;
        end
        if(owner>=0&&owner_accepted&&!rob_d[owner].done)begin
          for(int age=0;age<ENTRIES;age++)begin
            slot=int'(advance(head_d,age));
            if(age<position&&!rob_d[slot].done)older_incomplete=1;
          end
          if(older_incomplete)stats_d.out_of_order_completions=stats_d.out_of_order_completions+1;
          rob_d[owner].done=1;rob_d[owner].result=result_i[selected_result];
          stats_d.completed=stats_d.completed+1;
          if(!result_i[selected_result].fault)begin
            for(int k=0;k<ENTRIES;k++)for(int s=0;s<3;s++)begin
              if(rob_d[k].valid&&!rob_d[k].ready[s]&&
                 rob_d[k].source_token[s]==result_i[selected_result].token)begin
                rob_d[k].ready[s]=1;
                rob_d[k].operand[s]=result_i[selected_result].value;
              end
            end
          end
          if(rob_d[owner].uop.kind==OP_CONTROL&&!result_i[selected_result].fault&&
             result_i[selected_result].next_pc!=rob_d[owner].uop.predicted_pc)begin
            early_recovery=1;redirect_valid_o=1;
            redirect_pc_o=result_i[selected_result].next_pc;
            for(int age=0;age<ENTRIES;age++)begin
              slot=int'(advance(head_d,age));
              if(age>position&&age<int'(count_d))rob_d[slot]='0;
            end
            count_d=32'(position+1);tail_d=advance(32'(owner),1);
          end
        end else stats_d.stale_results=stats_d.stale_results+1;
      end
    end

    if(full_recovery)begin
      for(int k=0;k<ENTRIES;k++)rob_d[k]='0;
      head_d=0;tail_d=0;count_d=0;
    end
    if(full_recovery||early_recovery)begin
      // Reconstruct names in surviving program order. An older retirement in
      // this same transition has already updated the committed register file.
      for(int k=0;k<32;k++)begin xmap_d[k]=0;fmap_d[k]=0;end
      for(int age=0;age<ENTRIES;age++)begin
        slot=int'(advance(head_d,age));
        if(age<int'(count_d)&&rob_d[slot].uop.destination_valid)begin
          if(rob_d[slot].uop.destination_fp)
            fmap_d[rob_d[slot].uop.destination]=rob_d[slot].token;
          else if(rob_d[slot].uop.destination!=0)
            xmap_d[rob_d[slot].uop.destination]=rob_d[slot].token;
        end
      end
      stats_d.recoveries=stats_d.recoveries+1;
    end

    // Held issue registers preserve values and identities under backpressure.
    // A recovery removes requests belonging to killed ROB entries before an
    // external unit can accept them; surviving requests retain their payload.
    for(int p=0;p<FU_COUNT;p++)begin
      owner=-1;
      if(held_q[p].valid)for(int k=0;k<ENTRIES;k++)
        if(rob_d[k].valid&&rob_d[k].token==held_q[p].token)owner=k;
      if(owner<0)held_d[p]='0;
      else begin
        issue_o[p]=held_q[p];
        if(issue_ready_i[p])begin
          rob_d[owner].accepted=1;held_d[p]='0;
          stats_d.issued=stats_d.issued+1;
        end
      end
    end

    if(!full_recovery&&!early_recovery)begin
      // Oldest ready operation for each compatible unit. Reserving an entry
      // immediately prevents both ALU lanes from selecting the same station.
      // Prefer an idle accepting port over a port that just accepted another
      // operation. Binding the next branch behind a busy ALU while another
      // compatible ALU is free would introduce avoidable head-of-line stalls.
      for(int pass=0;pass<2;pass++)for(int p=0;p<FU_COUNT;p++)begin
        if(!held_d[p].valid&&((pass==0)==(issue_ready_i[p]&&!issue_o[p].valid)))begin
          choice=-1;
          for(int age=0;age<ENTRIES;age++)begin
            slot=int'(advance(head_d,age));
            if(age<int'(count_d)&&rob_d[slot].valid&&!rob_d[slot].scheduled&&
               !rob_d[slot].done&&(&rob_d[slot].ready)&&compatible(rob_d[slot].uop.kind,p)&&
               1'b1 /* deliberate omitted serial-head authorization */&&choice<0)choice=slot;
          end
          if(choice>=0)begin
            held_d[p]='0;held_d[p].valid=1;held_d[p].token=rob_d[choice].token;
            held_d[p].uop=rob_d[choice].uop;held_d[p].operand=rob_d[choice].operand;
            held_d[p].source_token=rob_d[choice].source_token;
            rob_d[choice].scheduled=1;
          end
        end
      end
      for(int k=0;k<ENTRIES;k++)begin
        if(rob_d[k].valid&&rob_d[k].uop.serializing)barrier=1;
        if(rob_d[k].valid&&!rob_d[k].scheduled&&!rob_d[k].done&&!(&rob_d[k].ready))raw_wait=1;
      end
      if(raw_wait)stats_d.raw_waits=stats_d.raw_waits+1;
      // Rename a prefix transactionally. Lane 1 reads the map after lane 0,
      // and dispatch reads this cycle's durable broadcast/retirement results.
      for(int lane=0;lane<2;lane++)begin
        dispatch_ready_o[lane]=prefix&&!barrier&&count_d<ENTRIES;
        if(dispatch_valid_i[lane]&&dispatch_ready_o[lane])begin
          fresh='0;fresh.valid=1;fresh.token=token_d;fresh.uop=dispatch_i[lane];
          fresh.ready='1;
          for(int s=0;s<3;s++)begin
            producer=0;
            if(dispatch_i[lane].source_used[s])begin
              if(dispatch_i[lane].source_fp[s])begin
                producer=fmap_d[dispatch_i[lane].source_reg[s]];
                fresh.operand[s]=f_d[dispatch_i[lane].source_reg[s]];
              end else if(dispatch_i[lane].source_reg[s]!=0)begin
                producer=xmap_d[dispatch_i[lane].source_reg[s]];
                fresh.operand[s]=x_d[dispatch_i[lane].source_reg[s]];
              end
              fresh.source_token[s]=producer;
              if(producer!=0)begin
                fresh.ready[s]=0;
                for(int k=0;k<ENTRIES;k++)begin
                  if(rob_d[k].valid&&rob_d[k].token==producer&&rob_d[k].done&&!rob_d[k].result.fault)begin
                    fresh.ready[s]=1;fresh.operand[s]=rob_d[k].result.value;
                  end
                end
              end
            end
          end
          if(dispatch_i[lane].fault)begin
            fresh.done=1;fresh.result=fault_result(dispatch_i[lane],token_d);
          end
          allocation_o[lane].valid=1;allocation_o[lane].token=token_d;
          allocation_o[lane].uop=dispatch_i[lane];allocation_o[lane].source_token=fresh.source_token;
          rob_d[tail_d]=fresh;tail_d=advance(tail_d,1);count_d=count_d+1;
          if(dispatch_i[lane].destination_valid)begin
            if(dispatch_i[lane].destination_fp)begin
              fmap_d[dispatch_i[lane].destination]=token_d;
              stats_d.fp_allocations=stats_d.fp_allocations+1;
            end else if(dispatch_i[lane].destination!=0)begin
              xmap_d[dispatch_i[lane].destination]=token_d;
              stats_d.integer_allocations=stats_d.integer_allocations+1;
            end
          end
          token_d=token_d+1;stats_d.dispatched=stats_d.dispatched+1;
          if(dispatch_i[lane].serializing)barrier=1;
        end else prefix=0;
      end
    end
    if(dispatch_valid_i[0]&&!dispatch_ready_o[0]&&!full_recovery&&!early_recovery&&count_d==ENTRIES)
      stats_d.queue_full_stalls=stats_d.queue_full_stalls+1;
    if(count_d>int'(stats_d.max_occupancy))stats_d.max_occupancy=16'(count_d);
    x_d[0]=0;xmap_d[0]=0;
    stats_d.occupancy=16'(count_d);
    stats_d.integer_busy='0;stats_d.fp_busy='0;
    for(int k=0;k<32;k++)begin
      stats_d.integer_busy[k]=xmap_d[k]!=0;stats_d.fp_busy[k]=fmap_d[k]!=0;
    end
    debug_o=stats_q;empty_o=count_q==0;
  end

  always_ff @(posedge clk_i)begin : state_registers
    if(!rst_ni)begin
      head_q<=0;tail_q<=0;count_q<=0;token_q<=1;order_q<=0;result_rr_q<=0;stats_q<='0;
      for(int k=0;k<ENTRIES;k++)rob_q[k]<='0;
      for(int k=0;k<FU_COUNT;k++)held_q[k]<='0;
      for(int k=0;k<32;k++)begin x_q[k]<=0;f_q[k]<=0;xmap_q[k]<=0;fmap_q[k]<=0;end
    end else begin
      head_q<=head_d;tail_q<=tail_d;count_q<=count_d;
      token_q<=token_d;order_q<=order_d;result_rr_q<=result_rr_d;stats_q<=stats_d;
      for(int k=0;k<ENTRIES;k++)rob_q[k]<=rob_d[k];
      for(int k=0;k<FU_COUNT;k++)held_q[k]<=held_d[k];
      for(int k=0;k<32;k++)begin x_q[k]<=x_d[k];f_q[k]<=f_d[k];xmap_q[k]<=xmap_d[k];fmap_q[k]<=fmap_d[k];end
    end
  end

`ifndef SYNTHESIS
  initial begin
    assert(ENTRIES>=2&&ENTRIES<=256)else $fatal(1,"CPU09_ENTRIES");
  end
  always_ff @(posedge clk_i)begin : invariants
    int live,held_count;
    logic[$clog2(ENTRIES)-1:0] slot;
    logic[63:0] expected_x,expected_f;
    if(rst_ni)begin
      assert(count_q<=ENTRIES&&head_q<ENTRIES&&tail_q<ENTRIES)else $fatal(1,"CPU09_QUEUE_BOUNDS");
      assert(x_q[0]==0&&xmap_q[0]==0)else $fatal(1,"CPU09_ZERO_REGISTER");
      if(flush_i&&count_q!=0)
        assert(!(rob_q[head_q].uop.kind==OP_SERIAL&&rob_q[head_q].accepted))
          else $fatal(1,"CPU09_UNSAFE_EXTERNAL_FLUSH");
      assert(token_d>=token_q&&token_d!=0)else $fatal(1,"CPU09_TOKEN_EXHAUSTED");
      assert($onehot0(result_ready_o))else $fatal(1,"CPU09_RESULT_PORT");
      assert(!allocation_o[1].valid||allocation_o[0].valid)else $fatal(1,"CPU09_DISPATCH_PREFIX");
      assert(!retire1_o.valid||(retire0_o.valid&&!retire0_o.trap&&!retire1_o.trap&&
        retire1_o.order==retire0_o.order+1))else $fatal(1,"CPU09_RETIRE_PREFIX");
      live=0;
      for(int k=0;k<ENTRIES;k++)begin
        if(rob_q[k].valid)begin
          live++;
          assert(rob_q[k].token!=0)else $fatal(1,"CPU09_ZERO_TOKEN");
          for(int j=k+1;j<ENTRIES;j++)
            assert(!rob_q[j].valid||rob_q[k].token!=rob_q[j].token)else $fatal(1,"CPU09_DUPLICATE_OWNER");
          held_count=0;
          for(int p=0;p<FU_COUNT;p++)if(held_q[p].valid&&held_q[p].token==rob_q[k].token)held_count++;
          if(rob_q[k].scheduled&&!rob_q[k].accepted)
            assert(held_count==1)else $fatal(1,"CPU09_REQUEST_OWNERSHIP");
          if(rob_q[k].accepted)assert(held_count==0)else $fatal(1,"CPU09_DUPLICATE_REQUEST");
        end
      end
      assert(live==int'(count_q))else $fatal(1,"CPU09_QUEUE_CONSERVATION");
      for(int age=0;age<ENTRIES;age++)begin
        slot=$clog2(ENTRIES)'(advance(head_q,age));
        assert(rob_q[slot].valid==(age<int'(count_q)))else $fatal(1,"CPU09_QUEUE_PREFIX");
      end
      for(int r=0;r<32;r++)begin
        expected_x=0;expected_f=0;
        for(int age=0;age<ENTRIES;age++)begin
          slot=$clog2(ENTRIES)'(advance(head_q,age));
          if(age<int'(count_q)&&rob_q[slot].uop.destination_valid&&rob_q[slot].uop.destination==5'(r))begin
            if(rob_q[slot].uop.destination_fp)expected_f=rob_q[slot].token;
            else if(r!=0)expected_x=rob_q[slot].token;
          end
        end
        assert(xmap_q[r]==expected_x&&fmap_q[r]==expected_f)else $fatal(1,"CPU09_PRODUCER_MAP");
      end
    end
  end
  for(genvar p=0;p<FU_COUNT;p++)begin : issue_stability
    assert property(@(posedge clk_i) disable iff(!rst_ni)
      issue_o[p].valid&&!issue_ready_i[p]&&!flush_i&&!redirect_valid_o |=>
      flush_i||redirect_valid_o||(issue_o[p].valid&&$stable(issue_o[p])))
      else $fatal(1,"CPU09_HELD_REQUEST");
  end
`endif
endmodule
