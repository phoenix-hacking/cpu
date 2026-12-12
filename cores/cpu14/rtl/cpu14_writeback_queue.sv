`timescale 1ns/1ps
// Independently held output lanes, one FIFO per durable write port. Ingress is
// round-robin among live producers, with at most one enqueue per lane/cycle.
// Input acceptance only transfers ownership into this queue. Busy clear is
// asserted exclusively with an accepted, currently owned output write.
module cpu14_writeback_queue #(
  parameter int PRODUCERS=6,WRITE_PORTS=2,DEPTH=3,REGISTERS=64
)(
  input logic clk_i,rst_ni,flush_i,recover_i,inclusive_i,
  input logic[63:0] recover_token_i,
  input cpu14_operand_pkg::writeback_owner_t owner_i[REGISTERS],
  input cpu14_operand_pkg::writeback_result_t result_i[PRODUCERS],
  output logic[PRODUCERS-1:0] result_ready_o,
  output cpu14_operand_pkg::writeback_result_t write_o[WRITE_PORTS],
  input logic[WRITE_PORTS-1:0] write_ready_i,
  output logic[WRITE_PORTS-1:0] durable_write_o,busy_clear_o,
  output int unsigned occupancy_o[WRITE_PORTS],
  output logic[63:0] enqueued_o,written_o,discarded_o
);
  import cpu14_operand_pkg::*;
  writeback_result_t queue_q[WRITE_PORTS][DEPTH],queue_d[WRITE_PORTS][DEPTH];
  int unsigned count_q[WRITE_PORTS],count_d[WRITE_PORTS],turn_q,turn_d;
  logic[63:0] enqueued_q,enqueued_d,written_q,written_d,discarded_q,discarded_d;
  function automatic logic live_result(input writeback_result_t value);
    logic unused_payload;unused_payload=^value.value;
    if(!value.valid||flush_i||int'(value.physical)>=REGISTERS)return 0;
    if(recover_i&&(value.token>recover_token_i||(inclusive_i&&value.token==recover_token_i)))return 0;
    return owner_i[int'(value.physical)].valid&&owner_i[int'(value.physical)].token==value.token&&
           owner_i[int'(value.physical)].generation==value.generation;
  endfunction
  always_comb begin
    int selected;
    logic duplicate;
    logic[PRODUCERS-1:0] used;
    selected=-1;duplicate=0;used='0;result_ready_o='0;durable_write_o='0;busy_clear_o='0;
    turn_d=turn_q;enqueued_d=enqueued_q;written_d=written_q;discarded_d=discarded_q;
    enqueued_o=enqueued_q;written_o=written_q;discarded_o=discarded_q;
    for(int port_id=0;port_id<WRITE_PORTS;port_id++)begin
      write_o[port_id]='0;occupancy_o[port_id]=count_q[port_id];count_d[port_id]=0;
      for(int slot=0;slot<DEPTH;slot++)queue_d[port_id][slot]='0;
      if(count_q[port_id]!=0&&rst_ni&&live_result(queue_q[port_id][0]))begin
        write_o[port_id]=queue_q[port_id][0];
        durable_write_o[port_id]=write_ready_i[port_id];busy_clear_o[port_id]=write_ready_i[port_id];
      end
      for(int slot=0;slot<DEPTH;slot++)if(slot<int'(count_q[port_id]))begin
        if(!live_result(queue_q[port_id][slot]))discarded_d++;
        else if(slot==0&&durable_write_o[port_id])written_d++;
        else begin queue_d[port_id][count_d[port_id]]=queue_q[port_id][slot];count_d[port_id]++;end
      end
    end
    // Obsolete responses are consumed and discarded so a killed producer can
    // drain. They never produce a durable-write or busy-clear indication.
    for(int producer=0;producer<PRODUCERS;producer++)if(rst_ni&&result_i[producer].valid&&!live_result(result_i[producer]))begin
      result_ready_o[producer]=1;used[producer]=1;discarded_d++;
    end
    if(rst_ni&&!flush_i)for(int port_id=0;port_id<WRITE_PORTS;port_id++)if(count_d[port_id]<32'(DEPTH))begin
      selected=-1;
      for(int offset=0;offset<PRODUCERS;offset++)if(selected<0&&!used[(int'(turn_q)+offset)%PRODUCERS]&&
          live_result(result_i[(int'(turn_q)+offset)%PRODUCERS]))selected=(int'(turn_q)+offset)%PRODUCERS;
      if(selected>=0)begin
        duplicate=0;
        for(int p=0;p<WRITE_PORTS;p++)for(int slot=0;slot<DEPTH;slot++)if(slot<int'(count_d[p])&&
            queue_d[p][slot].token==result_i[selected].token&&queue_d[p][slot].physical==result_i[selected].physical&&
            queue_d[p][slot].generation==result_i[selected].generation)duplicate=1;
        // Also cover a copy arriving on the original owner's write edge,
        // before the external busy/owner table observes that accepted write.
        for(int p=0;p<WRITE_PORTS;p++)if(durable_write_o[p]&&write_o[p].token==result_i[selected].token&&
            write_o[p].physical==result_i[selected].physical&&write_o[p].generation==result_i[selected].generation)duplicate=1;
        result_ready_o[selected]=1;used[selected]=1;turn_d=32'((selected+1)%PRODUCERS);
        if(duplicate)discarded_d++;
        else begin queue_d[port_id][count_d[port_id]]=result_i[selected];count_d[port_id]++;enqueued_d++;end
      end
    end
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      turn_q<=0;enqueued_q<=0;written_q<=0;discarded_q<=0;
      for(int p=0;p<WRITE_PORTS;p++)begin count_q[p]<=0;for(int s=0;s<DEPTH;s++)queue_q[p][s]<='0;end
    end else begin
      turn_q<=turn_d;enqueued_q<=enqueued_d;written_q<=written_d;discarded_q<=discarded_d;
      for(int p=0;p<WRITE_PORTS;p++)begin
        count_q[p]<=count_d[p];for(int s=0;s<DEPTH;s++)queue_q[p][s]<=queue_d[p][s];
`ifndef SYNTHESIS
        assert(count_d[p]<=32'(DEPTH))else $fatal(1,"CPU14_WRITEBACK_OVERFLOW");
        assert(busy_clear_o[p]==(write_o[p].valid&&write_ready_i[p]))else $fatal(1,"CPU14_EARLY_BUSY_CLEAR");
`endif
      end
    end
  end
`ifndef SYNTHESIS
  initial assert(PRODUCERS>0&&WRITE_PORTS>0&&WRITE_PORTS<=PRODUCERS&&DEPTH>0&&REGISTERS>0&&REGISTERS<=256)
    else $fatal(1,"CPU14_WRITEBACK_CONFIGURATION");
`endif
endmodule
