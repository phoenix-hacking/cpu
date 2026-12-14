`timescale 1ns/1ps
// Architectural-register scoreboard: a name has one pending writer until
// retirement. Sources retain the producer selected at dispatch. Completion
// forwarding removes a RAW wait without releasing the WAW reservation.
module cpu08_backend #(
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
  localparam int PW=$clog2(ENTRIES);
  typedef struct packed {
    logic valid,issued,launched,done;
    logic[63:0] token;
    uop_t uop;
    logic[2:0] ready;
    logic[2:0][63:0] operand,source_token;
    result_t result;
  } entry_t;
  entry_t q[ENTRIES],d[ENTRIES];
  issue_t hold_q[FU_COUNT],hold_d[FU_COUNT];
  logic[63:0] x_q[32],x_d[32],f_q[32],f_d[32];
  logic[63:0] int_busy[32],fp_busy[32];
  logic[PW-1:0] head_q,head_d,tail_q,tail_d;
  logic[PW:0] count_q,count_d;
  logic[63:0] token_q,token_d,order_q,order_d;
  logic[2:0] result_rr_q,result_rr_d;
  backend_debug_t stats_q,stats_d;
  logic bad_completion,token_exhaustion;

  function automatic int ring(input int base,offset);
    return (base+offset)%ENTRIES;
  endfunction
  function automatic logic compatible(input int unit_id,input op_kind_t kind);
    case(unit_id)
      FU_ALU0,FU_ALU1:return kind inside {OP_ALU,OP_CONTROL};
      FU_MDU:return kind==OP_MDU;
      FU_FP:return kind==OP_FP;
      default:return kind==OP_SERIAL;
    endcase
  endfunction

  always_comb begin : transition
    int winner,slot,valid_results,survivors;
    logic[PW-1:0] retire_slot;
    int available,selected,live_slot,idx;
    logic stop_retirement,full_recovery,raw_wait,waw_block;
    logic[63:0] branch_token,pending;
    cpu05_pkg::retire_t event_value;
    for(int i=0;i<ENTRIES;i++)d[i]=q[i];
    for(int p=0;p<FU_COUNT;p++)begin hold_d[p]=hold_q[p];issue_o[p]=hold_q[p];end
    for(int r=0;r<32;r++)begin
      x_d[r]=x_q[r];f_d[r]=f_q[r];x_o[r]=x_q[r];f_o[r]=f_q[r];
      int_busy[r]=0;fp_busy[r]=0;
    end
    head_d=head_q;tail_d=tail_q;count_d=count_q;
    token_d=token_q;order_d=order_q;result_rr_d=result_rr_q;
    stats_d=stats_q;stats_d.cycles=stats_q.cycles+1;
    retire0_o='0;retire1_o='0;redirect_valid_o=0;redirect_pc_o=0;
    dispatch_ready_o=0;allocation_o[0]='0;allocation_o[1]='0;
    result_ready_o=0;bad_completion=0;token_exhaustion=0;
    winner=-1;slot=-1;retire_slot=0;valid_results=0;survivors=0;
    available=0;selected=-1;live_slot=-1;idx=0;pending=0;branch_token=0;
    full_recovery=flush_i;stop_retirement=flush_i;raw_wait=0;waw_block=0;event_value='0;
    empty_o=count_q==0;debug_o=stats_q;

    // Retirement reads only previously completed entries. A completion accepted
    // on this edge becomes eligible on a subsequent edge, removing ambiguity
    // between writeback acceptance, durable forwarding and architectural state.
    if(commit_ready_i&&!flush_i)begin
      for(int lane=0;lane<2;lane++)begin
        retire_slot=PW'(ring(int'(head_q),lane));
        if(!stop_retirement && lane<int'(count_q) && q[retire_slot].done)begin
          if(lane==1 && (q[retire_slot].uop.kind==OP_SERIAL || q[retire_slot].result.fault))
            stop_retirement=1;
          else begin
            event_value=retirement(q[retire_slot].uop,q[retire_slot].result,order_d);
            if(lane==0)retire0_o=event_value;else retire1_o=event_value;
            if(event_value.rd_write)x_d[event_value.rd]=event_value.rd_data;
            if(event_value.fp_write)f_d[event_value.fd]=event_value.fd_data;
            d[retire_slot]='0;head_d=PW'(ring(int'(head_d),1));count_d=count_d-1;
            order_d=order_d+1;stats_d.retired=stats_d.retired+1;
            if(event_value.trap||q[retire_slot].result.serial_flush)begin
              full_recovery=1;redirect_valid_o=1;redirect_pc_o=event_value.next_pc;
            end
            if(event_value.trap||q[retire_slot].uop.kind==OP_SERIAL||q[retire_slot].result.serial_flush)
              stop_retirement=1;
          end
        end else stop_retirement=1;
      end
    end
    if(full_recovery)begin
      for(int i=0;i<ENTRIES;i++)d[i]='0;
      for(int p=0;p<FU_COUNT;p++)hold_d[p]='0;
      count_d=0;tail_d=head_d;
      stats_d.recoveries=stats_d.recoveries+1;
    end

    // A round-robin common result bus accepts exactly one response. Killed or
    // retired identities are drained, never mistaken for a recycled queue slot.
    for(int p=0;p<FU_COUNT;p++)if(result_i[p].valid)valid_results++;
    if(valid_results>1)stats_d.result_conflicts=stats_d.result_conflicts+1;
    for(int k=0;k<FU_COUNT;k++)begin
      int p;
      p=(int'(result_rr_q)+k)%FU_COUNT;
      if(winner<0 && result_i[p].valid)winner=p;
    end
    if(winner>=0)begin
      result_ready_o[winner]=1;result_rr_d=3'((winner+1)%FU_COUNT);
      for(int i=0;i<ENTRIES;i++)if(d[i].valid&&d[i].token==result_i[winner].token)slot=i;
      if(slot<0)stats_d.stale_results=stats_d.stale_results+1;
      else if(!d[slot].launched||d[slot].done)bad_completion=1;
      else begin
        d[slot].result=result_i[winner];d[slot].done=1; if(slot!=int'(head_d)&&d[slot].uop.destination_valid&&!d[slot].uop.destination_fp&&d[slot].uop.destination!=0)x_d[d[slot].uop.destination]=result_i[winner].value;
        stats_d.completed=stats_d.completed+1;
        if(slot!=int'(head_d))stats_d.out_of_order_completions=stats_d.out_of_order_completions+1;
        for(int i=0;i<ENTRIES;i++)begin
          for(int s=0;s<3;s++)begin
            if(d[i].valid&&!d[i].ready[s]&&d[i].source_token[s]==result_i[winner].token)begin
              d[i].ready[s]=1;d[i].operand[s]=result_i[winner].value;
            end
          end
        end
        if(d[slot].uop.kind==OP_CONTROL&&!result_i[winner].fault&&
           result_i[winner].next_pc!=d[slot].uop.predicted_pc)begin
          branch_token=d[slot].token;redirect_valid_o=1;redirect_pc_o=result_i[winner].next_pc;
          for(int i=0;i<ENTRIES;i++)begin
            if(d[i].valid&&d[i].token>branch_token)d[i]='0;
            if(d[i].valid)survivors++;
          end
          count_d=(PW+1)'(survivors);tail_d=PW'(ring(int'(head_d),survivors));
          for(int p=0;p<FU_COUNT;p++)if(hold_d[p].valid&&hold_d[p].token>branch_token)hold_d[p]='0;
          stats_d.recoveries=stats_d.recoveries+1;
        end
      end
    end

    // Presented requests are registered reservations. A newly ready older
    // instruction cannot replace a request which is already waiting on a unit.
    for(int p=0;p<FU_COUNT;p++)begin
      live_slot=-1;
      for(int i=0;i<ENTRIES;i++)if(d[i].valid&&d[i].token==hold_q[p].token)live_slot=i;
      issue_o[p]=hold_q[p];
      if(!hold_d[p].valid||live_slot<0||flush_i)issue_o[p].valid=0;
      if(issue_o[p].valid&&issue_ready_i[p])begin
        d[live_slot].launched=1;hold_d[p]='0;stats_d.issued=stats_d.issued+1;
      end
    end

    // Reconstruct reservations from surviving instructions, including completed
    // producers: completion forwarding does not release the one-writer rule.
    for(int i=0;i<ENTRIES;i++)begin
      if(d[i].valid&&d[i].uop.destination_valid)begin
        if(d[i].uop.destination_fp)fp_busy[d[i].uop.destination]=d[i].token;
        else if(d[i].uop.destination!=0)int_busy[d[i].uop.destination]=d[i].token;
      end
    end
    if(!redirect_valid_o&&!flush_i)begin
      for(int lane=0;lane<2;lane++)begin
        available=ENTRIES-int'(count_d);waw_block=0;
        if(dispatch_i[lane].destination_valid)begin
          if(dispatch_i[lane].destination_fp)waw_block=fp_busy[dispatch_i[lane].destination]!=0;
          else if(dispatch_i[lane].destination!=0)waw_block=int_busy[dispatch_i[lane].destination]!=0;
        end
        if(available>0&&!waw_block&&(lane==0||(dispatch_valid_i[0]&&dispatch_ready_o[0])))begin
          dispatch_ready_o[lane]=1;
          if(dispatch_valid_i[lane])begin
            slot=int'(tail_d);d[slot]='0;d[slot].valid=1;d[slot].token=token_d;
            d[slot].uop=dispatch_i[lane];d[slot].ready=3'b111;
            for(int s=0;s<3;s++)begin
              pending=0;
              if(dispatch_i[lane].source_used[s])begin
                if(dispatch_i[lane].source_fp[s])begin
                  pending=fp_busy[dispatch_i[lane].source_reg[s]];
                  d[slot].operand[s]=f_d[dispatch_i[lane].source_reg[s]];
                end else if(dispatch_i[lane].source_reg[s]!=0)begin
                  pending=int_busy[dispatch_i[lane].source_reg[s]];
                  d[slot].operand[s]=x_d[dispatch_i[lane].source_reg[s]];
                end
                d[slot].source_token[s]=pending;
                if(pending!=0)begin
                  d[slot].ready[s]=0;
                  for(int j=0;j<ENTRIES;j++)begin
                    if(d[j].valid&&d[j].token==pending&&d[j].done)begin
                      d[slot].ready[s]=1;d[slot].operand[s]=d[j].result.value;
                    end
                  end
                end
              end
            end
            if(dispatch_i[lane].fault)begin
              d[slot].done=1;d[slot].result=fault_result(dispatch_i[lane],token_d);
            end
            allocation_o[lane].valid=1;allocation_o[lane].token=token_d;
            allocation_o[lane].uop=dispatch_i[lane];allocation_o[lane].source_token=d[slot].source_token;
            if(dispatch_i[lane].destination_valid)begin
              if(dispatch_i[lane].destination_fp)fp_busy[dispatch_i[lane].destination]=token_d;
              else if(dispatch_i[lane].destination!=0)int_busy[dispatch_i[lane].destination]=token_d;
            end
            token_exhaustion=token_exhaustion||(token_d==64'hffffffffffffffff);
            token_d=token_d+1;tail_d=PW'(ring(int'(tail_d),1));count_d=count_d+1;
            stats_d.dispatched=stats_d.dispatched+1;
          end
        end else if(dispatch_valid_i[lane]&&(lane==0||dispatch_ready_o[0]))begin
          if(waw_block)stats_d.waw_stalls=stats_d.waw_stalls+1;
          if(available==0)stats_d.queue_full_stalls=stats_d.queue_full_stalls+1;
        end
      end
    end

    // Oldest-ready selection per compatible unit, with serial service restricted
    // to the actual queue head. Reserving one lane excludes it from every other.
    if(!flush_i)begin
      // Fill currently idle ports before reserving behind a busy or just-fired
      // port. Already held requests retain their original port and payload.
      for(int pass=0;pass<2;pass++)for(int p=0;p<FU_COUNT;p++)begin
        if(!hold_d[p].valid && ((pass==0)==(issue_ready_i[p]&&!issue_o[p].valid)))begin
          selected=-1;
          for(int age=0;age<ENTRIES;age++)begin
            idx=ring(int'(head_d),age);
            if(age<int'(count_d)&&d[idx].valid&&!d[idx].issued&&!d[idx].done&&
               d[idx].ready==3'b111&&compatible(p,d[idx].uop.kind)&&
               (p!=FU_SERIAL||age==0)&&selected<0)selected=idx;
          end
          if(selected>=0)begin
            hold_d[p]='0;hold_d[p].valid=1;hold_d[p].token=d[selected].token;
            hold_d[p].uop=d[selected].uop;hold_d[p].operand=d[selected].operand;
            hold_d[p].source_token=d[selected].source_token;d[selected].issued=1;
          end
        end
      end
    end
    for(int i=0;i<ENTRIES;i++)if(d[i].valid&&!d[i].issued&&!d[i].done&&d[i].ready!=3'b111)raw_wait=1;
    if(raw_wait)stats_d.raw_waits=stats_d.raw_waits+1;
    if(count_q!=0&&!q[head_q].done)stats_d.head_waits=stats_d.head_waits+1;
    stats_d.occupancy=16'(count_d);
    if(16'(count_d)>stats_q.max_occupancy)stats_d.max_occupancy=16'(count_d);
    stats_d.integer_busy=0;stats_d.fp_busy=0;
    for(int r=0;r<32;r++)begin stats_d.integer_busy[r]=int_busy[r]!=0;stats_d.fp_busy[r]=fp_busy[r]!=0;end
    x_d[0]=0;
  end

`ifndef SYNTHESIS
  initial assert(ENTRIES>=2 && ENTRIES<=32)else $fatal(1,"CPU08_QUEUE_CONFIGURATION");
`endif
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      head_q<=0;tail_q<=0;count_q<=0;token_q<=1;order_q<=0;result_rr_q<=0;stats_q<='0;
      for(int i=0;i<ENTRIES;i++)q[i]<='0;
      for(int p=0;p<FU_COUNT;p++)hold_q[p]<='0;
      for(int r=0;r<32;r++)begin x_q[r]<=0;f_q[r]<=0;end
    end else begin
`ifndef SYNTHESIS
      assert(!bad_completion)else $fatal(1,"CPU08_COMPLETION_OWNER");
      assert(!token_exhaustion)else $fatal(1,"CPU08_TOKEN_EXHAUSTION");
      assert(!dispatch_valid_i[1]||dispatch_valid_i[0])else $fatal(1,"CPU08_DISPATCH_PREFIX");
      assert(int'(count_d)<=ENTRIES)else $fatal(1,"CPU08_QUEUE_CONSERVATION");
      assert($onehot0(result_ready_o))else $fatal(1,"CPU08_RESULT_ARBITRATION");
      assert(x_d[0]==0)else $fatal(1,"CPU08_ZERO_REGISTER");
      for(int i=0;i<ENTRIES;i++)begin
        if(d[i].valid)begin
          for(int j=i+1;j<ENTRIES;j++)begin
            if(d[j].valid)begin
              assert(d[i].token!=d[j].token)else $fatal(1,"CPU08_UNIQUE_OWNER");
              if(d[i].uop.destination_valid&&d[j].uop.destination_valid&&
                 d[i].uop.destination_fp==d[j].uop.destination_fp&&
                 (d[i].uop.destination_fp||d[i].uop.destination!=0))
                assert(d[i].uop.destination!=d[j].uop.destination)else $fatal(1,"CPU08_SINGLE_WRITER");
            end
          end
        end
      end
`endif
      head_q<=head_d;tail_q<=tail_d;count_q<=count_d;token_q<=token_d;order_q<=order_d;result_rr_q<=result_rr_d;stats_q<=stats_d;
      for(int i=0;i<ENTRIES;i++)q[i]<=d[i];
      for(int p=0;p<FU_COUNT;p++)hold_q[p]<=hold_d[p];
      for(int r=0;r<32;r++)begin x_q[r]<=x_d[r];f_q[r]<=f_d[r];end
    end
  end
endmodule
