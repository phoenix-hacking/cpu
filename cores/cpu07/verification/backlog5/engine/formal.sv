`timescale 1ns/1ps
module cpu07_backlog5_engine #(parameter bit FAIR=0)(input logic clk_i,input logic pair_enable,
 input logic req_ready,input logic rsp_valid,input cpu05_pkg::mem_rsp_t rsp,
 input logic prediction_valid,input logic [63:0] prediction_pc,
 input logic [11:0] irq,input logic [63:0] time_value,input logic [4:0] register_index,
 output logic [12:0] witness);
 import cpu05_pkg::*;
 import cpu07_pkg::*;
 logic rst=0;
 always_ff @(posedge clk_i)rst<=1;
 logic req_valid,rsp_ready,reservation,halted;
 mem_req_t req;
 retire_t r0,r1;
 csr_state_t csr;
 logic [1:0] cv;
 logic [1:0][63:0] pc;
 logic [1:0][31:0] instruction;
 logic [1:0][2:0] length;
 logic pair_legal;
 pair_reason_t reason;
 cpu07_pairing pairing(.valid0_i(cv[0]),.valid1_i(cv[1]),.fault0_i(1'b0),.fault1_i(1'b0),
  .resources_ready_i(1'b1),.instruction0_i(instruction[0]),.instruction1_i(instruction[1]),.pair_o(pair_legal),.reason_o(reason));
 logic pred_accept,pred_cancel,resolve_valid,resolve_taken,resolve_trap;
 logic [63:0] resolve_pc,resolve_next,resolve_target;
 logic [31:0] resolve_instruction;
 logic [2:0] resolve_length;
 cpu05_engine engine(.clk_i,.rst_ni(rst),.irq_i(irq),.time_i(time_value),.req_valid_o(req_valid),.req_ready_i(req_ready),.req_o(req),
  .rsp_valid_i(rsp_valid),.rsp_ready_o(rsp_ready),.rsp_i(rsp),.reservation_clear_o(reservation),.retire0_o(r0),.retire1_o(r1),
  .csr_state_o(csr),.halted_o(halted),.candidate_valid_o(cv),.candidate_pc_o(pc),.candidate_insn_o(instruction),.candidate_len_o(length),
  .pair_allow_i(pair_enable&&pair_legal),.pred_valid_i(prediction_valid),.pred_pc_i(prediction_pc),.pred_accept_o(pred_accept),.pred_cancel_o(pred_cancel),
  .resolve_valid_o(resolve_valid),.resolve_pc_o(resolve_pc),.resolve_next_pc_o(resolve_next),.resolve_target_o(resolve_target),
  .resolve_taken_o(resolve_taken),.resolve_insn_o(resolve_instruction),.resolve_len_o(resolve_length),.resolve_trap_o(resolve_trap));
 logic held_pair_legal;
 pair_reason_t held_pair_reason;
 cpu07_pairing held_policy(.valid0_i(1'b1),.valid1_i(1'b1),.fault0_i(1'b0),.fault1_i(1'b0),
  .resources_ready_i(1'b1),.instruction0_i(engine.decoded0),.instruction1_i(engine.decoded1),
  .pair_o(held_pair_legal),.reason_o(held_pair_reason));
 logic past_valid=0;
 logic [3:0] last_state;
 logic [1:0] residence,age;
 logic [7:0] rank,layer,watchdog;
 always_comb begin
  age=engine.state==last_state?residence:0;
  case(engine.access_kind)
   2'd0:layer=52;
   2'd1:layer=35;
   2'd3:layer=18;
   default:layer=1;
  endcase
  case(engine.state)
   4'd0:rank=69;
   4'd1:rank=layer+16-8'(age);
   4'd2:rank=layer+12-8'(age);
   4'd3:rank=layer+8-8'(age);
   4'd4:rank=layer+4-8'(age);
   4'd5:rank=35;
   4'd6:rank=18;
   4'd7,4'd8:rank=1;
   4'd9:rank=74-8'(age);
   default:rank=76;
  endcase
 end
 always_ff @(posedge clk_i)begin
  if(!rst)begin last_state<=0;residence<=0;watchdog<=0;end
  else begin
   last_state<=engine.state;residence<=age+1;
   watchdog<=r0.valid?0:watchdog+1;
   if(FAIR)begin
    if(age==3)case(engine.state)
     4'd1:assume(engine.xlate_ready);
     4'd2:assume(engine.xlate_result);
     4'd3:assume(req_ready);
     4'd4:assume(rsp_valid);
     4'd9:assume(engine.wake);
     default:;
    endcase
    if(past_valid&&$past(rst)&&!r0.valid)assert(rank<$past(rank));
    assert(rank<=76);
    if(!r0.valid)begin assert(9'(watchdog)+9'(rank)<=80);assert(watchdog<80);end
   end
  end
 end
 for(genvar n=0;n<13;n++)begin : reachable
  always_ff @(posedge clk_i)if(rst)cover(witness[n]);
 end

 always_ff @(posedge clk_i)begin
  past_valid<=1;
  if(!rst)witness<=0;
  if(rst)begin
   if(engine.state>=4'd1&&engine.state<=4'd6)
    assert(!engine.sleep_q&&!engine.flush_q&&!engine.return_m_q&&!engine.return_s_q&&!engine.csr_flag);
   if(engine.state>=4'd1&&engine.state<=4'd6&&(engine.state>=4'd5||engine.access_kind!=2'd2))assert(!engine.fp_dirty_q);
   if(engine.pair_q)begin
    assert(!engine.sleep_q&&!engine.flush_q&&!engine.return_m_q&&!engine.return_s_q&&!engine.csr_flag&&!engine.fp_dirty_q);
    assert(engine.state==4'd0||engine.state==4'd6||engine.state==4'd7||
      ((engine.state==4'd1||engine.state==4'd2||engine.state==4'd3||engine.state==4'd4)&&engine.access_kind==2'd3));
    assert(held_pair_legal&&engine.simple0&&engine.simple1&&engine.alu_legal0&&engine.alu_legal1);
    assert(!(engine.raw0_q[1:0]!=3&&engine.illegal_c0));
    assert(!(engine.raw1_q[1:0]!=3&&engine.illegal_c1));
   end
   if((engine.state==4'd1||engine.state==4'd2||engine.state==4'd3||engine.state==4'd4)&&engine.access_kind==2'd2)
    assert(!engine.pair_q&&!engine.event1.valid&&engine.event0.valid);
   if(engine.state==4'd7)assert(engine.event0.valid&&engine.event1.valid==engine.pair_q);
   if(r1.valid)begin
    assert(r0.valid&&!r0.trap&&!r1.trap);
    assert(r1.order==r0.order+1&&r0.next_pc==r1.pc);
    assert(!r0.mem_valid&&!r1.mem_valid&&!r0.fp_write&&!r1.fp_write);
    assert(!(r0.rd_write&&r1.rd_write&&r0.rd==r1.rd));
   end
   if(engine.state==4'd7&&engine.pair_q)begin
    assert(engine.event1.valid&&engine.event0.valid);
    assert(!engine.event1.trap&&!engine.event0.trap);
    assert(engine.event1.order==engine.event0.order+1);
    assert(engine.event0.next_pc==engine.event1.pc);
    assert(!engine.event0.mem_valid&&!engine.event1.mem_valid&&!engine.event0.fp_write&&!engine.event1.fp_write);
    assert(!(engine.event0.rd_write&&engine.event1.rd_write&&engine.event0.rd==engine.event1.rd));
   end
   if(past_valid&&$past(rst)&&$past(engine.state)==4'd7)begin
    assert(r0==$past(engine.event0)&&r1==$past(engine.event1));
    assert(engine.pc==($past(engine.pair_q)?$past(engine.event1.next_pc):$past(engine.event0.next_pc)));
    assert(engine.x[$past(register_index)]==(($past(engine.pair_q)&&$past(engine.event1.rd_write)&&$past(engine.event1.rd)==$past(register_index))?$past(engine.event1.rd_data):
      ($past(engine.event0.rd_write)&&$past(engine.event0.rd)==$past(register_index))?$past(engine.event0.rd_data):$past(engine.x[register_index])));
    assert(engine.f[$past(register_index)]==(($past(engine.event0.fp_write)&&$past(engine.event0.fd)==$past(register_index))?$past(engine.event0.fd_data):$past(engine.f[register_index])));
   end
   if(past_valid&&$past(rst)&&$past(engine.state)>=4'd1&&$past(engine.state)<=4'd4&&$past(engine.access_kind)==2'd3)begin
    assert(engine.pc==$past(engine.pc)&&engine.raw0_q==$past(engine.raw0_q)&&engine.raw1_q==$past(engine.raw1_q));
    assert(engine.pair_q==$past(engine.pair_q));
    assert(engine.x[$past(register_index)]==$past(engine.x[register_index]));assert(engine.f[$past(register_index)]==$past(engine.f[register_index]));
   end
   if(past_valid&&$past(rst)&&$past(engine.state)==4'd8)begin
    assert(r0.valid&&r0.trap&&!r1.valid&&!r0.rd_write&&!r0.fp_write&&!r0.mem_valid);
   end
   witness[0]<=witness[0]||r1.valid;
   witness[1]<=witness[1]||r0.trap;
   witness[2]<=witness[2]||(pred_accept&&prediction_pc!=pc[0]+64'(length[0])+64'(length[1]));
   witness[3]<=witness[3]||(resolve_valid&&engine.prediction_q!=resolve_next);
   witness[4]<=witness[4]||pred_cancel;
   witness[5]<=witness[5]||(r0.valid&&!r1.valid);
   witness[6]<=witness[6]||reason==PAIR_RAW;
   witness[7]<=witness[7]||reason==PAIR_WAW;
   witness[8]<=witness[8]||(engine.state==4'd1&&age==3);
   witness[9]<=witness[9]||(engine.state==4'd2&&age==3);
   witness[10]<=witness[10]||(engine.state==4'd3&&age==3);
   witness[11]<=witness[11]||(engine.state==4'd4&&age==3);
   witness[12]<=witness[12]||(engine.state==4'd9&&age==3);
  end
 end
endmodule
