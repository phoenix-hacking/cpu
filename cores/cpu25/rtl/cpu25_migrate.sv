`timescale 1ns/1ps
// Page relocation is below the architectural PA. Each controller has a
// disjoint slot for every PA so two differently homed pages never alias.
// Old storage cannot be reused until the invalidation barrier closes.
module cpu25_migrate import cpu22_pkg::*; #(parameter int T=64)(
  input logic clk,rst_n,contain_i,request_i,restart_i,remove_i,readonly_i,
  input logic [11:0] page_i,input logic [1:0] dest_i,
  output logic ready_o,done_o,reject_o,stop_o,flush_o,
  input logic idle_i,flushed_i,
  output logic [T-1:0] shoot_o,input logic [T-1:0] ack_i,input logic [15:0] ack_gen_i,
  output logic [15:0] generation_o,output mapping_t [15:0] map_o,
  output logic valid_o,input logic accept_i,output transfer_t req_o,
  input logic reply_i,input line_t data_i,output logic [31:0] moves_o
);
  typedef enum logic [3:0] {RUN,DRAIN,SWEEP,GET,WAIT_READ,PUT,WAIT_WRITE,SHOOT,COMMIT} phase_t;
  phase_t state;
  logic [3:0] index_q,choice;
  logic available,restart;
  logic [1:0] source;
  mapping_t next_entry;
  logic [7:0] count;
  line_t buffer_q;
  always_comb begin
    choice=0;available=0;
    for(int i=15;i>=0;i--) if(!map_o[i].valid) begin choice=4'(i);available=1;end
    for(int i=0;i<16;i++) if(map_o[i].valid && map_o[i].page==page_i) begin choice=4'(i);available=1;end
  end
  assign ready_o=rst_n && state==RUN;
  assign stop_o=state!=RUN || request_i;
  assign flush_o=state==SWEEP;
  assign valid_o=state==GET || state==PUT;
  assign req_o='{state==PUT ? next_entry.dest : source,state==PUT,{next_entry.page,count},buffer_q};
  always_ff @(posedge clk) begin
    done_o<=0;reject_o<=0;
    if(!rst_n) begin
      state<=RUN;map_o<='0;generation_o<=0;shoot_o<=0;moves_o<=0;
      source<=0;next_entry<='0;index_q<=0;count<=0;restart<=0;buffer_q<=0;
    end else if(!contain_i) case(state)
      RUN: if(request_i) begin
        if(remove_i || &generation_o || (!restart_i && !available)) reject_o<=1;
        else begin
          state<=DRAIN;restart<=restart_i;
          source<=map_o[choice].valid ? map_o[choice].dest : page_i[11:10];
          next_entry<='{1'b1,page_i,dest_i,readonly_i};index_q<=choice;
        end
      end
      DRAIN: if(idle_i) state<=SWEEP;
      SWEEP: if(flushed_i) begin
        count<=0;
        if(restart || next_entry.dest==source) begin state<=SHOOT;shoot_o<='1;end
        else state<=GET;
      end
      GET: if(accept_i) state<=WAIT_READ;
      WAIT_READ: if(reply_i) begin buffer_q<=data_i;state<=PUT;end
      PUT: if(accept_i) state<=WAIT_WRITE;
      WAIT_WRITE: if(reply_i) begin
        count<=count+1'b1;
        if(&count) begin state<=SHOOT;shoot_o<='1;end
        else state<=GET;
      end
      SHOOT: begin
        if(ack_gen_i==generation_o) shoot_o<=shoot_o & ~ack_i;
        if(shoot_o==0 && idle_i) state<=COMMIT;
      end
      COMMIT: begin
        if(!restart) begin
          map_o[index_q]<=next_entry;
          if(source!=next_entry.dest) moves_o<=moves_o+1;
        end
        generation_o<=generation_o+1'b1;state<=RUN;done_o<=1;
      end
      default: state<=RUN;
    endcase
  end
`ifndef SYNTHESIS
  always_ff @(posedge clk) if(rst_n && state==COMMIT)
    assert(shoot_o==0) else $fatal(1,"EARLY_SHOOTDOWN");
`endif
endmodule
