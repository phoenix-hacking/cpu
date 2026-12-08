`timescale 1ns/1ps
// A finite set of independently named dynamic owners. Arbitrary producer and
// receiver choices before cycle eight exercise duplication and held offers.
// After cycle eight, no new ingress and continuous ready are the explicit
// fairness premise for the bounded drain assertion.
module cpu14_formal_completion #(
  parameter int OUTPUTS=1,KILL_KIND=0,NEGATIVE=0
)(
  input logic clk,
  input logic[1:0] send,receive,
  input logic[63:0] data0,data1,data2,data3,
  output logic[5:0] formal_seen=0
);
  import cpu08_pkg::*;import cpu11_pkg::*;import cpu14_completion_pkg::*;
  logic[5:0] cycle=0;
  wire rst_n=cycle!=0;
  always_ff @(posedge clk)if(cycle<63)cycle<=cycle+1;
  result_t incoming[2],offer[OUTPUTS];
  live_t live[4];
  logic[1:0] ingress_ready;
  logic[OUTPUTS-1:0] accept;
  logic[3:0] pending=0,completed=0,dead=0,pending_d,completed_d,dead_d;
  logic[63:0] expected_value[4];
  logic[63:0] data[4];
  logic flush,recover;
  completion_debug_t debug;
  logic[5:0] formal_cover;
  logic[7:0] accepted_count=0,durable_count=0,duplicate_count=0,killed_count=0;
  logic[7:0] accepted_next,durable_next,duplicate_next,killed_next;
  logic[3:0] accepted_once=0;
  logic[3:0] accepted_once_next;
  logic[63:0] values_next[4];

  always_comb begin
    data[0]=data0;data[1]=data1;data[2]=data2;data[3]=data3;
    flush=KILL_KIND==2&&cycle==6;
    recover=KILL_KIND==1&&cycle==6;
    for(int i=0;i<4;i++)begin
      live[i]='0;live[i].valid=!dead[i];live[i].issued=1;
      live[i].done=completed[i];live[i].token=64'(i+1);
    end
    for(int p=0;p<2;p++)begin
      incoming[p]='0;incoming[p].valid=rst_n&&cycle<8&&send[p];
      incoming[p].token=cycle<=4?64'(cycle):(p==0?64'd1:64'd2);
      incoming[p].value=data[int'(incoming[p].token)-1];
      incoming[p].next_pc=64'h1000+(incoming[p].token<<2);
      incoming[p].mem_addr=incoming[p].value^64'h9876_5432_abcd_0123;
      incoming[p].flags=5'(incoming[p].token);
    end
    for(int p=0;p<OUTPUTS;p++)begin
      accept[p]=offer[p].valid&&(cycle>=8||receive[p])&&!flush;
      if(recover&&offer[p].token>=3)accept[p]=0;
    end
    pending_d=pending;completed_d=completed;dead_d=dead;
    accepted_next=accepted_count;durable_next=durable_count;
    duplicate_next=duplicate_count;killed_next=killed_count;
    accepted_once_next=accepted_once;
    for(int i=0;i<4;i++)values_next[i]=expected_value[i];
    for(int i=0;i<4;i++)if(flush||(recover&&i>=2))begin
      if(pending_d[i])killed_next++;
      pending_d[i]=0;dead_d[i]=1;
    end
    for(int p=0;p<OUTPUTS;p++)if(accept[p])begin
      pending_d[int'(offer[p].token)-1]=0;
      completed_d[int'(offer[p].token)-1]=1;
      durable_next++;
    end
    for(int p=0;p<2;p++)if(incoming[p].valid&&ingress_ready[p])begin
      if(!dead_d[int'(incoming[p].token)-1]&&!completed_d[int'(incoming[p].token)-1])begin
        if(pending_d[int'(incoming[p].token)-1])duplicate_next++;
        else begin
          pending_d[int'(incoming[p].token)-1]=1;accepted_next++;
          accepted_once_next[int'(incoming[p].token)-1]=1;
          values_next[int'(incoming[p].token)-1]=incoming[p].value;
        end
      end
    end
    formal_cover='0;
    formal_cover[0]=accepted_count>=2;
    formal_cover[1]=offer[0].valid&&!accept[0];
    formal_cover[2]=duplicate_count!=0;
    formal_cover[3]=debug.backpressure!=0;
    formal_cover[4]=(KILL_KIND==0)?durable_count>=2:killed_count!=0;
    formal_cover[5]=cycle>=12&&accepted_count>=2&&pending==0&&debug.occupancy==0;
  end

  cpu14_completion_buffer #(.INPUTS(2),.OUTPUTS(OUTPUTS),.DEPTH(1),.ENTRIES(4)) dut(
    .clk_i(clk),.rst_ni(rst_n),.result_i(incoming),.ready_o(ingress_ready),
    .live_i(live),.flush_i(flush),.recover_i(recover),.recover_inclusive_i(1'b1),
    .recover_token_i(64'd3),.offer_o(offer),.accept_i(accept),.debug_o(debug));

  always_ff @(posedge clk)begin
    if(!rst_n)begin
      pending<=0;completed<=0;dead<=0;accepted_count<=0;durable_count<=0;
      duplicate_count<=0;killed_count<=0;accepted_once<=0;
      for(int i=0;i<4;i++)expected_value[i]<=0;
    end else begin
      for(int p=0;p<OUTPUTS;p++)if(offer[p].valid)begin
        assert(offer[p].token>=1&&offer[p].token<=4);
        assert(pending[int'(offer[p].token)-1]);
        assert(offer[p].value==(expected_value[int'(offer[p].token)-1]^(NEGATIVE?64'd1:64'd0))); // formal_completion_value:
        assert(offer[p].next_pc==64'h1000+(offer[p].token<<2));
        assert(offer[p].mem_addr==(offer[p].value^64'h9876_5432_abcd_0123));
        assert(offer[p].flags==5'(offer[p].token));
        if(accept[p])assert(!completed[int'(offer[p].token)-1]&&!dead[int'(offer[p].token)-1]);
        for(int q=p+1;q<OUTPUTS;q++)if(offer[q].valid)assert(offer[p].token!=offer[q].token);
        if($past(rst_n)&&$past(offer[p].valid&&!accept[p]&&!flush&&
            !(recover&&offer[p].token>=3)))assert(offer[p]==$past(offer[p]));
      end
      assert(accepted_count==durable_count+killed_count+8'($countones(pending)));
      if(cycle>=13)assert(pending==0&&debug.occupancy==0);
      pending<=pending_d;completed<=completed_d;dead<=dead_d;
      accepted_count<=accepted_next;durable_count<=durable_next;
      duplicate_count<=duplicate_next;killed_count<=killed_next;
      accepted_once<=accepted_once_next;
      for(int i=0;i<4;i++)expected_value[i]<=values_next[i];
      formal_seen<=formal_seen|formal_cover;
      cover(formal_cover[0]);cover(formal_cover[1]);cover(formal_cover[2]);
      cover(formal_cover[3]);cover(formal_cover[4]);cover(formal_cover[5]);
    end
  end
endmodule
