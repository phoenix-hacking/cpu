`timescale 1ns/1ps
// One output tile in execution, two ordered commands buffered. A pause holds
// private state after the last issued beat. Cancellation never retracts a beat.
module cpu24_matrix import cpu24_pkg::*; #(parameter int TILE=2)(
  input logic clk,rst_n,
  input logic [71:0] scratch_xor_i,output logic scratch_ce_o,scratch_ue_o,
  input logic submit_i,input command_t command_i,output logic ready_o,
  input logic map_valid_i,input mapping_t map_i,output logic map_ready_o,
  output logic [15:0] generation_o,
  input logic pause_i,abort_i,reset_i,irq_enable_i,consume_i,
  output logic paused_o,busy_o,reset_done_o,irq_o,complete_o,
  output completion_t completion_o,
  output logic valid_o,write_o,output logic [31:0] addr_o,data_o,
  input logic ready_i,response_i,error_i,input logic [63:0] rdata_i,
  output logic [31:0] reads_o,writes_o,macs_o
);
  typedef enum logic [3:0] {IDLE,CHECK,FILL,READ_WAIT,MAC,STORE,WRITE_WAIT,
                            ADVANCE,SCRUB,REPORT} state_t;
  state_t state;
  command_t d,head;
  logic full,empty,pop,flushing,cancel;
  logic [7:0] row,col;
  logic [3:0] k;
  logic [1:0] slot;
  logic [3:0][7:0] operands;
  logic signed [31:0] accum[4];
  logic [31:0] va,operand;
  logic [8:0] count;
  logic start,accept,done,skip;
  status_t outcome;
  wire stop_now=reset_i || flushing || cancel || abort_i;
  wire waiting=state==READ_WAIT || state==WRITE_WAIT;
  wire active=state!=IDLE && state!=SCRUB && state!=REPORT;
  wire [7:0] out_row=row+8'(slot[1]);
  wire [7:0] out_col=col+8'(slot[0]);
  wire last=(TILE==1 || slot==3);
  wire end_k=8'(k)+8'd1==d.k;
  assign busy_o=state!=IDLE || !empty || flushing;
  assign paused_o=pause_i && active && !waiting && !stop_now;
  assign ready_o=rst_n && !full && !flushing && !reset_i;
  assign pop=state==IDLE && !empty;
  assign complete_o=state==REPORT;
  assign irq_o=complete_o && irq_enable_i;
  cpu24_queue queue(.clk,.rst_n,.push_i(submit_i && ready_o),.pop_i(pop),
    .command_i,.head_o(head),.full_o(full),.empty_o(empty));
  always_comb begin
    operand=accum[slot];
    skip=0;
    if(state==STORE || state==WRITE_WAIT) begin
      va=d.c+32'(out_row)*32'(d.ldc)+4*32'(out_col);
      skip=out_row>=d.m || out_col>=d.n;
    end else if(!slot[1]) begin
      va=d.a+(32'(row)+32'(slot[0]))*32'(d.lda)+32'(k);
      skip=row+8'(slot[0])>=d.m;
    end else begin
      va=d.b+32'(k)*32'(d.ldb)+32'(out_col);
      skip=out_col>=d.n;
    end
    start=(state==FILL || state==STORE) && !skip && !stop_now && !pause_i;
  end
  logic [7:0] read_byte;
  cpu24_dma dma(.clk,.rst_n,.map_valid_i,.map_i,.map_ready_o,.generation_o,
    .start_i(start),.write_i(state==STORE),.va_i(va),.data_i(operand),
    .ctx_i(d.ctx),.gen_i(d.generation),.accept_o(accept),.done_o(done),
    .status_o(outcome),.byte_o(read_byte),.valid_o,.write_o,.addr_o,.data_o,
    .ready_i,.response_i,.error_i,.rdata_i);
  logic [3:0] ce,ue;
  assign scratch_ce_o=state==MAC && !paused_o && !stop_now && |ce && !(|ue);
  assign scratch_ue_o=state==MAC && !paused_o && !stop_now && |ue;
  cpu24_tensor_sram sram(.clk,.scratch_xor_i,.ce_o(ce),.ue_o(ue),.clear_i(!rst_n || state==SCRUB || state==ADVANCE),
    .fill_i(state==READ_WAIT && done && outcome==OK),.bank_i(slot),
    .index_i(k),.data_i(read_byte),.operands_o(operands));

  task automatic finish_cmd(input status_t result,input logic [31:0] fault);
    completion_o.status<=result;
    completion_o.fault_va<=fault;
    state<=SCRUB;
  endtask
  always_ff @(posedge clk) begin
    reset_done_o<=0;
    if(!rst_n) begin
      state<=IDLE;d<='0;completion_o<='0;count<=0;flushing<=0;cancel<=0;
      row<=0;col<=0;slot<=0;k<=0;reads_o<=0;writes_o<=0;macs_o<=0;
      for(int i=0;i<4;i++) accum[i]<=0;
    end else begin
      if(reset_i) flushing<=1;
      if(abort_i && (active || pop)) cancel<=1;
      if(active && !waiting && stop_now)
        finish_cmd((reset_i || flushing) ? RESET : ABORTED,0);
      else if(!paused_o) case(state)
        IDLE: begin
          if(pop) begin
            d<=head;row<=0;col<=0;k<=0;slot<=0;count<=0;
            completion_o<='{head.ctx,head.generation,head.tag,head.guest_file,head.guest_epoch,OK,9'd0,32'd0};
            state<=CHECK;
          end else if(flushing && !reset_i) begin flushing<=0;reset_done_o<=1;end
        end
        CHECK: if(!legal(d)) finish_cmd(BAD_DESCRIPTOR,0);else state<=FILL;
        FILL,READ_WAIT: begin
          if(start && accept) state<=READ_WAIT;
          if((state==FILL && skip) || done) begin
            if(done && outcome!=OK) finish_cmd(outcome,va);
            else begin
              if(done) reads_o<=reads_o+1;
              state<=FILL;
              if(slot==(TILE==1 ? 2'd2 : 2'd3)) begin
                slot<=0;
                if(end_k) begin k<=0;state<=MAC;end
                else k<=k+1'b1;
              end else slot<=slot+(TILE==1 ? 2'd2 : 2'd1);
            end
          end
        end
        MAC: if(|ue) finish_cmd(BUS_ERROR,va);else begin
          for(int i=0;i<TILE;i++) for(int j=0;j<TILE;j++)
            accum[2*i+j]<=accum[2*i+j]+$signed(operands[i])*$signed(operands[2+j]);
          macs_o<=macs_o+((TILE==2 && row+1<d.m) ? 2 : 1)*((TILE==2 && col+1<d.n) ? 2 : 1);
          if(end_k) begin k<=0;state<=STORE;end
          else k<=k+1'b1;
        end
        STORE,WRITE_WAIT: begin
          if(start && accept) state<=WRITE_WAIT;
          if((state==STORE && skip) || done) begin
            if(done && outcome!=OK) finish_cmd(outcome,va);
            else begin
              if(done) begin count<=count+1'b1;writes_o<=writes_o+1;end
              slot<=slot+1'b1;
              state<=last ? ADVANCE : STORE;
            end
          end
        end
        ADVANCE: begin
          for(int i=0;i<4;i++) accum[i]<=0;
          slot<=0;
          if(32'(col)+TILE<32'(d.n)) begin col<=col+8'(TILE);state<=FILL;end
          else if(32'(row)+TILE<32'(d.m)) begin
            row<=row+8'(TILE);col<=0;state<=FILL;
          end else finish_cmd(OK,0);
        end
        SCRUB: begin
          completion_o.visible<=count;d<='0;cancel<=0;
          for(int i=0;i<4;i++) accum[i]<=0;
          state<=REPORT;
        end
        REPORT: if(consume_i) begin state<=IDLE;completion_o<='0;end
        default: state<=IDLE;
      endcase
    end
  end
`ifndef SYNTHESIS
  initial assert(TILE==1 || TILE==2);
  assert property(@(posedge clk) disable iff(!rst_n)
    complete_o && !consume_i |=> complete_o && $stable(completion_o));
  assert property(@(posedge clk) disable iff(!rst_n)
    (paused_o || complete_o) |-> !valid_o && !done);
`endif
endmodule
