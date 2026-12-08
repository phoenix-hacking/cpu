`timescale 1ns/1ps
// Actual fabric plus an independent ledger of granted transfers. The value
// oracle comes from external accepted writes, never from the DUT's PRF or
// returned data. This finite schedule spans initial delayed writes, partial
// capture, bank/remote contention, recovery, retained-generation reuse, and
// a second consumer which reads the stored replicas.
module cpu14_formal_fabric #(
  parameter int MODE=0,PORTS=1,KIND=0
)(
  input logic clk,
  input logic[1:0] write_delay_a,write_delay_b,
  input logic[63:0] value_a,value_b,next_value_a,next_value_b,
  output logic[5:0] formal_seen=0
);
  import cpu14_scalable_pkg::*;
  logic[5:0] cycle=0;
  wire rst_n=cycle!=0;
  logic[1:0] delay_a=0,delay_b=0;
  logic[63:0] first_a=0,first_b=0,second_a=0,second_b=0;
  always_ff @(posedge clk)begin
    if(cycle<63)cycle<=cycle+1;
    if(cycle==0)begin
      delay_a<=write_delay_a;delay_b<=write_delay_b;
      first_a<=value_a;first_b<=value_b;second_a<=next_value_a;second_b<=next_value_b;
    end
  end
  scalable_owner_t owner[2][2];
  scalable_consumer_t consumer[1];
  scalable_write_t write[2];
  logic[2:0] ready[1];
  logic[2:0][63:0] operand[1];
  logic[63:0] snapshot[2][2];
  route_event_t launch[1][3],arrival[1][3],cancel[1][3];
  fabric_wait_event_t waiting[1][3];
  fabric_write_event_t writes[2];
  fabric_debug_t debug;
  logic recover;
  logic[2:0] pending=0,captured=0,pending_next,captured_next;
  logic[63:0] pending_value[3],pending_due[3],captured_value[3];
  logic[63:0] pending_value_next[3],pending_due_next[3],captured_value_next[3];
  logic[63:0] active_token=0,active_token_next;
  logic[5:0] formal_cover;
  logic[7:0] launched=0,arrived=0,cancelled=0;
  logic[7:0] launched_next,arrived_next,cancelled_next;
  int reads[2][2],remote[2];
  logic[63:0] expected_a,expected_b;
  logic active;

  always_comb begin
    for(int n=0;n<2;n++)for(int p=0;p<2;p++)owner[n][p]='0;
    owner[0][1].valid=1;
    owner[0][1].token=(KIND==2&&cycle>=9)?64'd21:64'd11;
    owner[0][1].busy=(cycle<=6'(2+delay_a))||(KIND==2&&cycle==9);
    owner[0][1].cluster=0;
    owner[1][0].valid=1;
    owner[1][0].token=(KIND==2&&cycle>=10)?64'd22:64'd12;
    owner[1][0].busy=(cycle<=6'(4+delay_b))||(KIND==2&&cycle==10);
    owner[1][0].cluster=MODE==MODE_CLUSTERED;
    write[0]='0;write[1]='0;
    if(cycle==6'(2+delay_a)||(KIND==2&&cycle==9))begin
      write[0].valid=1;write[0].physical=1;write[0].token=owner[0][1].token;
      write[0].value=cycle==9?second_a:first_a;
    end
    if(cycle==6'(4+delay_b)||(KIND==2&&cycle==10))begin
      write[1].valid=1;write[1].fp=1;write[1].physical=0;
      write[1].token=owner[1][0].token;write[1].cluster=MODE==MODE_CLUSTERED;
      write[1].value=cycle==10?second_b:first_b;
    end
    recover=KIND==1&&cycle==4;
    consumer[0]='0;
    consumer[0].valid=(cycle>=1&&cycle<=12&&!(KIND==1&&cycle>=4))||(cycle>=14&&cycle<=21);
    consumer[0].token=cycle>=14?64'd101:64'd100;
    consumer[0].cluster=MODE==MODE_CLUSTERED;
    for(int s=0;s<3;s++)begin
      consumer[0].source[s].used=1;
      consumer[0].source[s].fp=s==2;
      consumer[0].source[s].physical=s==2?8'd0:8'd1;
      consumer[0].source[s].home=(s==2)&&(MODE==MODE_CLUSTERED);
      consumer[0].source[s].generation=(s==2?64'd12:64'd11)+
        (KIND==2&&cycle>=14?64'd10:64'd0);
    end
    expected_a=(KIND==2&&cycle>=14)?second_a:first_a;
    expected_b=(KIND==2&&cycle>=14)?second_b:first_b;
    active=consumer[0].valid&&!recover;
    pending_next=pending;captured_next=captured;active_token_next=active_token;
    launched_next=launched;arrived_next=arrived;cancelled_next=cancelled;
    for(int h=0;h<2;h++)begin
      reads[h][0]=0;reads[h][1]=0;remote[h]=0;
    end
    for(int s=0;s<3;s++)begin
      pending_value_next[s]=pending_value[s];pending_due_next[s]=pending_due[s];
      captured_value_next[s]=captured_value[s];
      if(launch[0][s].valid)begin
        pending_next[s]=1;pending_value_next[s]=s==2?expected_b:expected_a;
        pending_due_next[s]=debug.cycles+64'((MODE==MODE_CLUSTERED&&s!=2)?3:2);
        launched_next++;
        if(launch[0][s].kind==ROUTE_PRF)reads[launch[0][s].home][launch[0][s].fp]=reads[launch[0][s].home][launch[0][s].fp]+1;
        if(launch[0][s].home!=launch[0][s].cluster&&MODE==MODE_CLUSTERED)remote[launch[0][s].home]=remote[launch[0][s].home]+1;
      end
      if(arrival[0][s].valid)begin
        pending_next[s]=0;captured_next[s]=1;captured_value_next[s]=pending_value[s];arrived_next++;
      end
      if(cancel[0][s].valid)begin pending_next[s]=0;cancelled_next++;end
    end
    if(!active||active_token!=consumer[0].token)begin
      captured_next=0;
      for(int s=0;s<3;s++)captured_value_next[s]=0;
      active_token_next=active?consumer[0].token:0;
    end
    formal_cover[0]=debug.bypass_launches!=0;
    formal_cover[1]=debug.prf_reads!=0;
    formal_cover[2]=MODE==MODE_CENTRAL?debug.owner_waits!=0:
      (PORTS==2?debug.prf_reads>=2:(debug.bank_waits!=0||debug.remote_waits!=0));
    formal_cover[3]=ready[0]!=0&&ready[0]!=3'b111;
    formal_cover[4]=KIND==1?cancelled!=0:
      (KIND==2?cycle>=10&&cycle<=12&&ready[0]==3'b111:cycle<=12&&ready[0]==3'b111);
    formal_cover[5]=cycle>=14&&ready[0]==3'b111;
  end

  cpu14_delivery_fabric #(.ENTRIES(1),.REGS(2),.BANKS(1)) dut(
    .clk_i(clk),.rst_ni(rst_n),.mode_i(2'(MODE)),.read_port_limit_i(2'(PORTS)),
    .remote_port_limit_i(2'(PORTS)),.local_latency_i(8'd2),.remote_latency_i(8'd3),
    .owner_i(owner),.consumer_i(consumer),.write_i(write),.flush_i(1'b0),
    .recover_i(recover),.recover_inclusive_i(1'b1),.recover_token_i(64'd99),
    .source_ready_o(ready),.source_value_o(operand),.snapshot_o(snapshot),
    .launch_event_o(launch),.arrival_event_o(arrival),.cancel_event_o(cancel),
    .wait_event_o(waiting),.write_event_o(writes),.debug_o(debug));

  always_ff @(posedge clk)begin
    if(!rst_n)begin
      pending<=0;captured<=0;active_token<=0;launched<=0;arrived<=0;cancelled<=0;
      for(int s=0;s<3;s++)begin pending_value[s]<=0;pending_due[s]<=0;captured_value[s]<=0;end
    end else begin
      assert(debug.cycles==64'(cycle)-1);
      if(active_token==consumer[0].token&&consumer[0].valid)begin
        assert(ready[0]==captured);
        for(int s=0;s<3;s++)if(captured[s])assert(operand[0][s]==captured_value[s]);
      end else assert(ready[0]==0);
      for(int s=0;s<3;s++)begin
        if(launch[0][s].valid)begin
          assert(active&&active_token==consumer[0].token&&!pending[s]&&!captured[s]);
          assert(launch[0][s].source_index==2'(s));
          assert(launch[0][s].consumer_token==consumer[0].token);
          assert(launch[0][s].generation==consumer[0].source[s].generation);
          assert(launch[0][s].value==(s==2?expected_b:expected_a));
          assert(launch[0][s].due_cycle==pending_due_next[s]);
          assert(launch[0][s].kind==ROUTE_PRF||launch[0][s].kind==ROUTE_BYPASS);
        end
        if(pending[s])begin
          if(!active||active_token!=consumer[0].token)assert(cancel[0][s].valid&&!arrival[0][s].valid);
          else if(debug.cycles==pending_due[s])assert(arrival[0][s].valid&&!cancel[0][s].valid);
          else assert(!arrival[0][s].valid&&!cancel[0][s].valid);
        end else assert(!arrival[0][s].valid&&!cancel[0][s].valid);
        if(arrival[0][s].valid)begin
          assert(arrival[0][s].value==pending_value[s]);
          assert(arrival[0][s].consumer_token==active_token);
          assert(arrival[0][s].cycle==pending_due[s]);
        end
        if(cancel[0][s].valid)assert(cancel[0][s].consumer_token==active_token);
      end
      for(int h=0;h<2;h++)begin
        if(MODE!=MODE_CENTRAL)for(int n=0;n<2;n++)assert(reads[h][n]<=PORTS);
        assert(remote[h]<=PORTS);
      end
      for(int p=0;p<2;p++)if(write[p].valid)begin
        assert(writes[p].valid&&writes[p].replicas==2'b11);
        assert(writes[p].value==write[p].value&&writes[p].token==write[p].token);
      end
      assert(launched==arrived+cancelled+8'($countones(pending)));
      if(cycle==12&&KIND!=1)assert(ready[0]==3'b111);
      if(cycle==21)assert(ready[0]==3'b111);
      if(cycle==23)assert(pending==0&&ready[0]==0);
      pending<=pending_next;captured<=captured_next;active_token<=active_token_next;
      launched<=launched_next;arrived<=arrived_next;cancelled<=cancelled_next;
      for(int s=0;s<3;s++)begin
        pending_value[s]<=pending_value_next[s];pending_due[s]<=pending_due_next[s];
        captured_value[s]<=captured_value_next[s];
      end
      formal_seen<=formal_seen|formal_cover;
      cover(formal_cover[0]);cover(formal_cover[1]);cover(formal_cover[2]);
      cover(formal_cover[3]);cover(formal_cover[4]);cover(formal_cover[5]);
    end
  end
endmodule
