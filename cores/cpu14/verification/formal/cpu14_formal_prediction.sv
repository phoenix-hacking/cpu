`timescale 1ns/1ps
// Prediction proves only timing/ownership. Data is independently sampled from
// the external producer response. Missing, faulted, changed-owner and killed
// promises must cancel, and variable-latency execution is never promised.
module cpu14_formal_prediction #(
  parameter int REMOTE=0,KIND=0,NEGATIVE=0
)(
  input logic clk,
  input logic[63:0] result_value,reused_value,
  output logic[5:0] formal_seen=0
);
  import cpu08_pkg::*;import cpu14_scalable_pkg::*;import cpu14_qualification_pkg::*;
  logic[5:0] cycle=0;
  wire rst_n=cycle!=0;
  logic[63:0] expected_result=0,expected_reused=0;
  always_ff @(posedge clk)begin
    if(cycle<63)cycle<=cycle+1;
    if(cycle==0)begin expected_result<=result_value;expected_reused<=reused_value;end
  end
  scalable_owner_t owner[2][2];
  scalable_consumer_t consumer[1];
  scalable_write_t write[2];
  issue_t producer[FU_COUNT];
  result_t producer_result[FU_COUNT];
  logic[FU_COUNT-1:0] producer_accept;
  prediction_event_t prediction[1][3],prediction_cancel[1][3];
  prediction_debug_t prediction_debug;
  logic[2:0] ready[1];
  logic[2:0][63:0] operand[1];
  logic[63:0] snapshot[2][2];
  route_event_t launch[1][3],arrival[1][3],cancel[1][3];
  fabric_wait_event_t waiting[1][3];
  fabric_write_event_t writes[2];
  fabric_debug_t debug;
  logic recover;
  logic promised=0,promise_done=0,route_pending=0,captured=0;
  logic[63:0] due=0,expected_capture=0;
  logic[63:0] current_consumer=0;
  logic[5:0] formal_cover;
  logic[3:0] reserved_count=0,fulfilled_count=0,cancelled_count=0;
  logic[63:0] expected_generation;

  always_comb begin
    for(int n=0;n<2;n++)for(int p=0;p<2;p++)owner[n][p]='0;
    owner[0][1].valid=1;owner[0][1].busy=cycle<=14;
    owner[0][1].token=(cycle>=12||(KIND==3&&cycle>=6))?64'd21:64'd11;
    expected_generation=cycle>=12?64'd21:64'd11;
    consumer[0]='0;
    consumer[0].valid=(cycle>=1&&cycle<=10&&!(KIND==4&&cycle>=6))||(cycle>=12&&cycle<=19);
    consumer[0].token=cycle>=12?64'd101:64'd100;
    consumer[0].cluster=1'(REMOTE);
    consumer[0].source[0].used=1;consumer[0].source[0].physical=1;
    consumer[0].source[0].generation=expected_generation;
    write[0]='0;write[1]='0;
    if(cycle==14)begin
      write[0].valid=1;write[0].physical=1;write[0].token=21;write[0].value=expected_reused;
    end
    producer_accept='0;
    for(int p=0;p<FU_COUNT;p++)begin producer[p]='0;producer_result[p]='0;end
    if(cycle==5)begin
      producer[KIND==5?FU_MDU:FU_ALU0].valid=1;
      producer[KIND==5?FU_MDU:FU_ALU0].token=11;
      producer[KIND==5?FU_MDU:FU_ALU0].uop.kind=KIND==5?OP_MDU:OP_ALU;
      producer_accept[KIND==5?FU_MDU:FU_ALU0]=1;
    end
    if(cycle==6&&KIND!=1)begin
      producer_result[KIND==5?FU_MDU:FU_ALU0].valid=1;
      producer_result[KIND==5?FU_MDU:FU_ALU0].token=11;
      producer_result[KIND==5?FU_MDU:FU_ALU0].value=expected_result;
      producer_result[KIND==5?FU_MDU:FU_ALU0].fault=KIND==2;
    end
    recover=KIND==4&&cycle==6;
    formal_cover[0]=KIND==5?cycle==5&&producer_accept[FU_MDU]:prediction[0][0].valid;
    formal_cover[1]=cycle==6&&!ready[0][0];
    formal_cover[2]=KIND==0?launch[0][0].valid&&cycle==6:
      (KIND==5?cycle==7&&reserved_count==0:prediction_cancel[0][0].valid);
    formal_cover[3]=KIND==0?cycle==10&&ready[0][0]:cycle==10&&!ready[0][0];
    formal_cover[4]=cycle>=12&&launch[0][0].valid;
    formal_cover[5]=cycle==19&&ready[0][0]&&operand[0][0]==expected_reused;
  end

  cpu14_predictive_fabric #(.ENTRIES(1),.REGS(2),.BANKS(1)) dut(
    .clk_i(clk),.rst_ni(rst_n),.predictive_enable_i(1'b1),
    .producer_i(producer),.producer_accept_i(producer_accept),.producer_result_i(producer_result),
    .prediction_o(prediction),.prediction_cancel_o(prediction_cancel),.prediction_debug_o(prediction_debug),
    .mode_i(REMOTE?MODE_CLUSTERED:MODE_BANKED),.read_port_limit_i(2'd1),.remote_port_limit_i(2'd1),
    .local_latency_i(8'd2),.remote_latency_i(8'd3),.owner_i(owner),.consumer_i(consumer),.write_i(write),
    .flush_i(1'b0),.recover_i(recover),.recover_inclusive_i(1'b1),.recover_token_i(64'd99),
    .source_ready_o(ready),.source_value_o(operand),.snapshot_o(snapshot),
    .launch_event_o(launch),.arrival_event_o(arrival),.cancel_event_o(cancel),
    .wait_event_o(waiting),.write_event_o(writes),.debug_o(debug));

  always_ff @(posedge clk)begin
    if(!rst_n)begin
      promised<=0;promise_done<=0;route_pending<=0;captured<=0;current_consumer<=0;
      reserved_count<=0;fulfilled_count<=0;cancelled_count<=0;due<=0;expected_capture<=0;
    end else begin
      assert(debug.cycles==64'(cycle)-1);
      assert(prediction_debug.reserved==64'(reserved_count));
      assert(prediction_debug.fulfilled==64'(fulfilled_count));
      assert(prediction_debug.cancelled==64'(cancelled_count));
      if(KIND==5)assert(!prediction[0][0].valid&&!prediction_cancel[0][0].valid&&reserved_count==0);
      for(int s=1;s<3;s++)begin
        assert(!prediction[0][s].valid&&!prediction_cancel[0][s].valid);
        assert(!launch[0][s].valid&&!arrival[0][s].valid&&!cancel[0][s].valid);
      end
      if(prediction[0][0].valid)begin
        assert(cycle==5&&KIND!=5&&!promised&&!route_pending&&!ready[0][0]);
        assert(prediction[0][0].port_id==FU_ALU0);
        assert(prediction[0][0].result_cycle==debug.cycles+1);
        assert(prediction[0][0].route.due_cycle==debug.cycles+1+64'(REMOTE?3:2));
        assert(prediction[0][0].route.consumer_token==100&&prediction[0][0].route.generation==11);
        promised<=1;reserved_count<=reserved_count+1;
      end
      if(prediction_cancel[0][0].valid)begin
        assert(cycle==6&&promised&&!promise_done&&KIND>=1&&KIND<=4);
        assert(prediction_cancel[0][0].route.consumer_token==100);
        case(KIND)
          1:assert(prediction_cancel[0][0].reason==PREDICT_MISSING);
          2:assert(prediction_cancel[0][0].reason==PREDICT_FAULT);
          3:assert(prediction_cancel[0][0].reason==PREDICT_OWNER);
          4:assert(prediction_cancel[0][0].reason==PREDICT_KILLED);
          default:assert(0);
        endcase
        promise_done<=1;cancelled_count<=cancelled_count+1;
      end
      if(launch[0][0].valid)begin
        assert(!route_pending&&!captured&&consumer[0].valid);
        if(cycle<12)begin
          assert(KIND==0&&cycle==6&&promised&&!promise_done);
          assert(launch[0][0].value==(expected_result^(NEGATIVE?64'd1:64'd0))); // formal_prediction_value:
          fulfilled_count<=fulfilled_count+1;promise_done<=1;
        end else begin
          assert(cycle==14);assert(launch[0][0].value==expected_reused);
        end
        expected_capture<=cycle<12?expected_result:expected_reused;
        due<=debug.cycles+64'(REMOTE?3:2);route_pending<=1;
      end
      if(arrival[0][0].valid)begin
        assert(route_pending&&debug.cycles==due&&arrival[0][0].value==expected_capture);
        route_pending<=0;captured<=1;
      end else if(route_pending)assert(debug.cycles!=due);
      assert(!cancel[0][0].valid);
      if(current_consumer==consumer[0].token&&consumer[0].valid)begin
        assert(ready[0][0]==captured);
        if(captured)assert(operand[0][0]==expected_capture);
      end else begin
        assert(!ready[0][0]);captured<=0;
        current_consumer<=consumer[0].valid?consumer[0].token:0;
      end
      if(cycle<15)assert(snapshot[0][1]==0);
      else assert(snapshot[0][1]==expected_reused);
      if(cycle==10)assert(ready[0][0]==(KIND==0));
      if(cycle==19)assert(ready[0][0]&&operand[0][0]==expected_reused);
      formal_seen<=formal_seen|formal_cover;
      cover(formal_cover[0]);cover(formal_cover[1]);cover(formal_cover[2]);
      cover(formal_cover[3]);cover(formal_cover[4]);cover(formal_cover[5]);
    end
  end
endmodule
