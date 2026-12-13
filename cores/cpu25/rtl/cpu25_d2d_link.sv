`timescale 1ns/1ps
// One ordered channel. Logical sequence = {28-bit era, 4-bit index}.
// Replay retains the entire sequence and payload. The training epoch
// fences delayed frames. ACK carries the cumulative next expected ID.
module cpu25_d2d_link #(
  parameter int W=128, DEPTH=4, WIDTH=256, LATENCY=2, RETRIES=3,
  parameter int TIMEOUT=2*LATENCY+DEPTH*((W+72+WIDTH-1)/WIDTH)+8
)(
  input logic clk,rst_n,input cpu25_pkg::control_t control_i,
  input logic valid_i,output logic ready_o,input logic [W-1:0] data_i,
  output logic valid_o,input logic ready_i,output logic [W-1:0] data_o,
  output cpu25_pkg::health_t health_o
);
  localparam int BITS=W+72, BEATS=(BITS+WIDTH-1)/WIDTH, A=$clog2(DEPTH);
  typedef struct packed {
    logic [7:0] epoch;
    logic [31:0] number;
    logic [15:0] length;
    logic [W-1:0] payload;
    logic [15:0] crc;
  } frame_t;
  typedef struct packed {
    logic [7:0] epoch;
    logic [31:0] next_id;
    logic [15:0] crc;
  } ack_t;
  // CRC-16/CCITT-FALSE. The ACK body occupies the low 40 bits only.
  function automatic logic [15:0] crc16(input logic [BITS-17:0] bits,input int size);
    logic [15:0] c;
    c=16'hffff;
    for(int i=size-1;i>=0;i--) c={c[14:0],1'b0} ^ ((c[15]^bits[i]) ? 16'h1021 : 0);
    return c;
  endfunction
  logic [W-1:0] replay_buf[DEPTH];
  logic [31:0] head,tail,cursor,expected,sent_until;
  logic [31:0] timeout_q,attempts,serializer;
  logic [7:0] epoch;
  logic up,poison,launch,push,consume,expire,ack_progress,ack_bad;
  frame_t tx,rx,held_frame,pipe_q[LATENCY];
  ack_t ack_tx,ack_rx,held_ack,reverse_q[LATENCY];
  logic [LATENCY-1:0] forward_v,reverse_v;
  logic rx_v,ack_v,good,duplicate,accept,send_ack,out_valid;
  wire [31:0] fill=tail-head;
  assign ready_o=up && fill<DEPTH && !(&tail);
  assign push=valid_i && ready_o;
  assign valid_o=out_valid && !poison && !control_i.lost_state;
  assign consume=valid_o && ready_i;
  wire any_wire=(|forward_v) || (|reverse_v);
  assign health_o.empty=fill==0 && !out_valid && !any_wire && serializer==0;
  assign health_o.up=up;
  assign health_o.epoch=epoch;
  assign health_o.poison=poison;
  assign health_o.admitted=tail;
  assign expire=up && head!=tail && timeout_q>=TIMEOUT-1 && !ack_progress;
  cpu25_sideband_mgr management(.clk,.rst_n,.reset_tx(control_i.reset_tx),.reset_rx(control_i.reset_rx),
    .lost_state(control_i.lost_state),.exhausted((expire && attempts>=RETRIES) || (&tail && head==tail)),
    .up,.poison,.epoch,.retrains(health_o.retrains));
  assign launch=up && cursor<tail && serializer==0 && !expire;
  always_comb begin
    tx='0;
    if(launch) begin
      tx.epoch=epoch;
      tx.number=cursor;
      tx.length=control_i.bad_length ? 16'(W+1) : 16'(W);
      tx.payload=replay_buf[cursor[A-1:0]];
      tx.crc=crc16(tx[BITS-1:16],BITS-16);
      if(control_i.flip && int'(control_i.bit_index)<BITS)
        tx[$clog2(BITS)'(control_i.bit_index)]=~tx[$clog2(BITS)'(control_i.bit_index)];
    end
  end
  assign rx=control_i.release_frame ? held_frame : pipe_q[LATENCY-1];
  assign rx_v=up && (control_i.release_frame || forward_v[LATENCY-1]);
  assign good=rx_v && rx.epoch==epoch && rx.length==16'(W) &&
              rx.crc==crc16(rx[BITS-1:16],BITS-16);
  assign duplicate=good && rx.number<expected;
  assign accept=good && rx.number==expected && (!out_valid || ready_i);
  assign send_ack=accept || duplicate;
  always_comb begin
    ack_tx='0;
    if(send_ack) begin
      ack_tx.epoch=epoch;
      ack_tx.next_id=expected+32'(accept);
      ack_tx.crc=crc16((BITS-16)'(ack_tx[55:16]),40) ^ 16'(control_i.bad_ack);
    end
  end
  assign ack_rx=control_i.release_ack ? held_ack : reverse_q[LATENCY-1];
  assign ack_v=up && (control_i.release_ack || reverse_v[LATENCY-1]);
  assign ack_bad=ack_v && (ack_rx.epoch!=epoch || ack_rx.next_id>sent_until ||
                 ack_rx.crc!=crc16((BITS-16)'(ack_rx[55:16]),40));
  assign ack_progress=ack_v && !ack_bad && ack_rx.next_id>head;
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      head<=0;tail<=0;cursor<=0;expected<=0;sent_until<=0;
      serializer<=0;timeout_q<=0;attempts<=0;
      forward_v<='0;reverse_v<='0;out_valid<=0;data_o<=0;
      held_frame<='0;held_ack<='0;
      health_o.frames<=0;health_o.resent<=0;health_o.crc_errors<=0;
      health_o.duplicate<=0;health_o.delivered<=0;health_o.busy<=0;
      health_o.peak<=0;health_o.bad_acks<=0;health_o.acks<=0;health_o.wire_bits<=0;
    end else begin
      if(consume) begin out_valid<=0;health_o.delivered<=health_o.delivered+1;end
      if(!up) begin
        forward_v<=0;reverse_v<=0;serializer<=0;timeout_q<=0;cursor<=head;
      end else begin
        if(push) begin
          replay_buf[tail[A-1:0]]<=data_i;tail<=tail+1;
          if(fill>=health_o.peak) health_o.peak<=fill+1;
        end
        // The width limits issue rate. The independent ACK lane is 56 bits.
        forward_v[0]<=launch && !control_i.drop && !control_i.hold_frame;
        reverse_v[0]<=send_ack && !control_i.drop_ack && !control_i.hold_ack;
        if(launch) pipe_q[0]<=tx;
        if(send_ack) reverse_q[0]<=ack_tx;
        for(int i=1;i<LATENCY;i++) begin
          forward_v[i]<=forward_v[i-1];reverse_v[i]<=reverse_v[i-1];
          if(forward_v[i-1]) pipe_q[i]<=pipe_q[i-1];
          if(reverse_v[i-1]) reverse_q[i]<=reverse_q[i-1];
        end
        if(launch && control_i.hold_frame) held_frame<=tx;
        if(send_ack && control_i.hold_ack) held_ack<=ack_tx;
        if(serializer!=0) serializer<=serializer-1;
        if(launch || serializer!=0) health_o.busy<=health_o.busy+1;
        if(launch) begin
          serializer<=BEATS-1;
          cursor<=cursor+1;
          health_o.frames<=health_o.frames+1;
          if(cursor>=sent_until) sent_until<=cursor+1;
          else health_o.resent<=health_o.resent+1;
        end
        if(send_ack) health_o.acks<=health_o.acks+1;
        health_o.wire_bits<=health_o.wire_bits+(launch ? BITS : 0)+(send_ack ? 56 : 0);
        if(rx_v && !good) health_o.crc_errors<=health_o.crc_errors+1;
        if(ack_bad) health_o.bad_acks<=health_o.bad_acks+1;
        if(duplicate) health_o.duplicate<=health_o.duplicate+1;
        if(accept) begin
          out_valid<=1;data_o<=rx.payload;expected<=expected+1;
        end
        if(head==tail || ack_progress || expire) timeout_q<=0;
        else timeout_q<=timeout_q+1;
        if(ack_progress) begin
          head<=ack_rx.next_id;attempts<=0;
          if(cursor<ack_rx.next_id) cursor<=ack_rx.next_id;
        end else if(expire) begin
          cursor<=head;attempts<=attempts+1;
        end
      end
    end
  end
`ifndef SYNTHESIS
  initial assert(DEPTH>=2 && (DEPTH&(DEPTH-1))==0 && LATENCY>0 && WIDTH>0 && BITS<=1024);
  always_ff @(posedge clk) if(rst_n) begin
    assert(head<=expected && expected<=sent_until && sent_until<=tail &&
           head<=cursor && cursor<=tail && fill<=DEPTH) else $fatal(1,"REPLAY_CONSERVATION");
    assert(expected==health_o.delivered+32'(out_valid)) else $fatal(1,"DELIVERY_COUNT");
    if(accept) assert(rx.number==expected && rx.epoch==epoch) else $fatal(1,"EXACT_ID");
  end
  assert property (@(posedge clk) disable iff(!rst_n || poison || control_i.lost_state)
    valid_o && !ready_i |=> valid_o && $stable(data_o));
`endif
endmodule
