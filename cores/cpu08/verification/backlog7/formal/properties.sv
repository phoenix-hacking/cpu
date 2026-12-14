`timescale 1ns/1ps
module cpu08_backlog7_properties #(parameter int PROPERTY=0,parameter bit BASE=0)(
 input logic clk_i,input logic [5:0] property_select,input logic [1:0] offer,input cpu08_pkg::uop_t supplied_operation[2],
 input logic [4:0] unit_ready,input cpu08_pkg::result_t response[5],
 input logic commit,flush,input logic [4:0] observed_register,
 output logic bad,output logic [4:0] witness);
 import cpu05_pkg::*;import cpu08_pkg::*;
 uop_t operation[2];logic [1:0] valid,ready;logic rst=0;always_ff @(posedge clk_i)rst<=1;
 issue_t issue[5];logic [4:0] result_ready;
 retire_t retire0,retire1;
 logic redirect,empty;logic[63:0] redirect_pc,x[32],f[32];
 allocation_t allocation[2];backend_debug_t debug;
 cpu08_backend #(.ENTRIES(2)) dut(.clk_i,.rst_ni(BASE?rst:1'b1),.dispatch_valid_i(valid),.dispatch_i(operation),.dispatch_ready_o(ready),
  .issue_ready_i(unit_ready),.issue_o(issue),.result_i(response),.result_ready_o(result_ready),.commit_ready_i(commit),.flush_i(flush),
  .retire0_o(retire0),.retire1_o(retire1),.redirect_valid_o(redirect),.redirect_pc_o(redirect_pc),.empty_o(empty),.x_o(x),.f_o(f),.allocation_o(allocation),.debug_o(debug));
 logic current_invariant,next_invariant;logic [31:0] next_fragments;
 logic bad_operands,bad_effects,bad_progress;
 logic [4:0] current_rank,next_rank;
 logic [15:0] property_checks;
 logic head_service,safe_round_robin,safe_holds,head_ready,safe_birth,stable_identity;
 logic [63:0] expected_integer,expected_fp;
 function automatic logic compatible_unit(input int p,input op_kind_t kind);
  case(p)
   FU_ALU0,FU_ALU1:return kind inside {OP_ALU,OP_CONTROL};
   FU_MDU:return kind==OP_MDU;
   FU_FP:return kind==OP_FP;
   default:return kind==OP_SERIAL;
  endcase
 endfunction
 function automatic logic [3:0] rr_distance(input logic [2:0] start,input int p);
  return 4'(p)>=4'(start)?4'(p)-4'(start):4'(p)+4'd5-4'(start);
 endfunction
 always_comb begin
  next_fragments='1;
  for(int lane=0;lane<2;lane++)begin
   operation[lane]=supplied_operation[lane];operation[lane].destination={3'b0,supplied_operation[lane].destination[1:0]};
   for(int a=0;a<3;a++)operation[lane].source_reg[a]={3'b0,supplied_operation[lane].source_reg[a][1:0]};
  end
  valid={offer[1]&&offer[0]&&dut.token_q<6,offer[0]&&dut.token_q<7};
  assume(operation[0].kind<=OP_SERIAL&&operation[1].kind<=OP_SERIAL);
  current_invariant=dut.count_q<=2&&dut.token_q>=1&&dut.token_q<=7&&dut.result_rr_q<5;
  current_invariant&=dut.tail_q==(dut.head_q^dut.count_q[0]);
  current_invariant&=dut.q[dut.head_q].valid==(dut.count_q!=0);
  current_invariant&=dut.q[!dut.head_q].valid==(dut.count_q==2);
  if(dut.count_q==2)current_invariant&=dut.q[dut.head_q].token<dut.q[!dut.head_q].token;
  for(int i=0;i<2;i++)begin
   current_invariant&=dut.q[i].token<dut.token_q&&dut.q[i].result.token<dut.token_q;
   current_invariant&=dut.q[i].uop.destination<4;
   for(int a=0;a<3;a++)current_invariant&=dut.q[i].source_token[a]<dut.token_q&&dut.q[i].uop.source_reg[a]<4;
  end
  for(int i=0;i<2;i++)if(dut.q[i].valid)begin
   current_invariant&=dut.q[i].token>0&&dut.q[i].token<dut.token_q&&dut.q[i].uop.kind<=OP_SERIAL;
   current_invariant&=!dut.q[i].launched||dut.q[i].issued;
   current_invariant&=!dut.q[i].issued||dut.q[i].ready==7;
   current_invariant&=!dut.q[i].done||(dut.q[i].result.valid&&dut.q[i].result.token==dut.q[i].token);
   for(int j=i+1;j<2;j++)if(dut.q[j].valid)begin
    current_invariant&=dut.q[i].token!=dut.q[j].token;
    if(dut.q[i].uop.destination_valid&&dut.q[j].uop.destination_valid&&
       dut.q[i].uop.destination_fp==dut.q[j].uop.destination_fp&&(dut.q[i].uop.destination_fp||dut.q[i].uop.destination!=0))
       current_invariant&=dut.q[i].uop.destination!=dut.q[j].uop.destination;
   end
   for(int a=0;a<3;a++)if(!dut.q[i].ready[a])begin
    current_invariant&=dut.q[i].source_token[a]!=0&&dut.q[i].source_token[a]<dut.q[i].token;
    current_invariant&=(dut.q[0].valid&&dut.q[0].token==dut.q[i].source_token[a]&&!dut.q[0].done)||
             (dut.q[1].valid&&dut.q[1].token==dut.q[i].source_token[a]&&!dut.q[1].done);
   end
   if(dut.q[i].issued&&!dut.q[i].launched&&!dut.q[i].done)
    current_invariant&=(dut.hold_q[0].valid&&dut.hold_q[0].token==dut.q[i].token)||(dut.hold_q[1].valid&&dut.hold_q[1].token==dut.q[i].token)||(dut.hold_q[2].valid&&dut.hold_q[2].token==dut.q[i].token)||(dut.hold_q[3].valid&&dut.hold_q[3].token==dut.q[i].token)||(dut.hold_q[4].valid&&dut.hold_q[4].token==dut.q[i].token);
  end
  for(int h=0;h<5;h++)begin
   current_invariant&=dut.hold_q[h].token<dut.token_q;
   if(dut.hold_q[h].valid)begin
    current_invariant&=(dut.q[0].valid&&dut.q[0].token==dut.hold_q[h].token&&dut.q[0].issued&&!dut.q[0].launched&&!dut.q[0].done)||
             (dut.q[1].valid&&dut.q[1].token==dut.hold_q[h].token&&dut.q[1].issued&&!dut.q[1].launched&&!dut.q[1].done);
   end
   for(int j=h+1;j<5;j++)current_invariant&=!dut.hold_q[h].valid||!dut.hold_q[j].valid||dut.hold_q[h].token!=dut.hold_q[j].token;
  end
  current_invariant&=dut.x_q[0]==0;
  current_invariant&=!dut.hold_q[FU_SERIAL].valid||(dut.count_q!=0&&dut.hold_q[FU_SERIAL].token==dut.q[dut.head_q].token);
  next_fragments[0]=dut.count_d<=2&&dut.token_d>=1&&dut.token_d<=7&&dut.result_rr_d<5;
  next_fragments[1]&=dut.tail_d==(dut.head_d^dut.count_d[0]);
  next_fragments[2]&=dut.d[dut.head_d].valid==(dut.count_d!=0);
  next_fragments[3]&=dut.d[!dut.head_d].valid==(dut.count_d==2);
  if(dut.count_d==2)next_fragments[4]&=dut.d[dut.head_d].token<dut.d[!dut.head_d].token;
  for(int i=0;i<2;i++)begin
   next_fragments[5]&=dut.d[i].token<dut.token_d&&dut.d[i].result.token<dut.token_d;
   next_fragments[6]&=dut.d[i].uop.destination<4;
   for(int a=0;a<3;a++)next_fragments[7]&=dut.d[i].source_token[a]<dut.token_d&&dut.d[i].uop.source_reg[a]<4;
  end
  for(int i=0;i<2;i++)if(dut.d[i].valid)begin
   next_fragments[8]&=dut.d[i].token>0&&dut.d[i].token<dut.token_d&&dut.d[i].uop.kind<=OP_SERIAL;
   next_fragments[9]&=!dut.d[i].launched||dut.d[i].issued;
   next_fragments[10]&=!dut.d[i].issued||dut.d[i].ready==7;
   next_fragments[11]&=!dut.d[i].done||(dut.d[i].result.valid&&dut.d[i].result.token==dut.d[i].token);
   for(int j=i+1;j<2;j++)if(dut.d[j].valid)begin
    next_fragments[12]&=dut.d[i].token!=dut.d[j].token;
    if(dut.d[i].uop.destination_valid&&dut.d[j].uop.destination_valid&&
       dut.d[i].uop.destination_fp==dut.d[j].uop.destination_fp&&(dut.d[i].uop.destination_fp||dut.d[i].uop.destination!=0))
       next_fragments[13]&=dut.d[i].uop.destination!=dut.d[j].uop.destination;
   end
   for(int a=0;a<3;a++)if(!dut.d[i].ready[a])begin
    next_fragments[14]&=dut.d[i].source_token[a]!=0&&dut.d[i].source_token[a]<dut.d[i].token;
    next_fragments[15]&=(dut.d[0].valid&&dut.d[0].token==dut.d[i].source_token[a]&&!dut.d[0].done)||
             (dut.d[1].valid&&dut.d[1].token==dut.d[i].source_token[a]&&!dut.d[1].done);
   end
   if(dut.d[i].issued&&!dut.d[i].launched&&!dut.d[i].done)
    next_fragments[16]&=(dut.hold_d[0].valid&&dut.hold_d[0].token==dut.d[i].token)||(dut.hold_d[1].valid&&dut.hold_d[1].token==dut.d[i].token)||(dut.hold_d[2].valid&&dut.hold_d[2].token==dut.d[i].token)||(dut.hold_d[3].valid&&dut.hold_d[3].token==dut.d[i].token)||(dut.hold_d[4].valid&&dut.hold_d[4].token==dut.d[i].token);
  end
  for(int h=0;h<5;h++)begin
   next_fragments[17]&=dut.hold_d[h].token<dut.token_d;
   if(dut.hold_d[h].valid)begin
    next_fragments[18]&=(dut.d[0].valid&&dut.d[0].token==dut.hold_d[h].token&&dut.d[0].issued&&!dut.d[0].launched&&!dut.d[0].done)||
             (dut.d[1].valid&&dut.d[1].token==dut.hold_d[h].token&&dut.d[1].issued&&!dut.d[1].launched&&!dut.d[1].done);
   end
   for(int j=h+1;j<5;j++)next_fragments[19]&=!dut.hold_d[h].valid||!dut.hold_d[j].valid||dut.hold_d[h].token!=dut.hold_d[j].token;
  end
  next_fragments[20]=dut.x_d[0]==0;
  next_fragments[21]=!dut.hold_d[FU_SERIAL].valid||(dut.count_d!=0&&dut.hold_d[FU_SERIAL].token==dut.d[dut.head_d].token);
  if(!BASE)assume(current_invariant);
  bad_operands=0;
  for(int i=0;i<2;i++)for(int j=0;j<2;j++)if(dut.q[i].valid&&dut.d[j].valid&&dut.q[i].token==dut.d[j].token)
   for(int a=0;a<3;a++)begin
    if(dut.q[i].ready[a])bad_operands|=!dut.d[j].ready[a]||dut.d[j].operand[a]!=dut.q[i].operand[a];
    else if(dut.d[j].ready[a])begin
     logic matched;matched=0;
     for(int r=0;r<5;r++)if(response[r].valid&&result_ready[r]&&response[r].token==dut.q[i].source_token[a]&&response[r].value==dut.d[j].operand[a])matched=1;
     bad_operands|=!matched;
    end
   end
  bad_effects=0;
  if(retire1.valid)bad_effects|=!retire0.valid||retire0.trap||retire1.trap||retire1.order!=retire0.order+1;
  if(retire0.valid)bad_effects|=!dut.q[dut.head_q].valid||!dut.q[dut.head_q].done||retire0!=retirement(dut.q[dut.head_q].uop,dut.q[dut.head_q].result,dut.order_q);
  if(dut.count_q!=0&&!dut.q[dut.head_q].done)bad_effects|=retire0.valid||retire1.valid;
  if(commit&&!flush&&dut.count_q!=0&&dut.q[dut.head_q].done&&dut.q[dut.head_q].result.fault)
   bad_effects|=!retire0.valid||!retire0.trap||retire1.valid||dut.count_d!=0||!redirect||
    dut.x_d[observed_register]!=dut.x_q[observed_register]||dut.f_d[observed_register]!=dut.f_q[observed_register];

  if(retire1.valid)bad_effects|=retire1!=retirement(dut.q[!dut.head_q].uop,dut.q[!dut.head_q].result,dut.order_q+1);
  bad_effects|=dut.order_d!=dut.order_q+64'(retire0.valid)+64'(retire1.valid);
  expected_integer=dut.x_q[observed_register];expected_fp=dut.f_q[observed_register];
  if(retire0.valid&&retire0.rd_write&&retire0.rd==observed_register)expected_integer=retire0.rd_data;
  if(retire1.valid&&retire1.rd_write&&retire1.rd==observed_register)expected_integer=retire1.rd_data;
  if(observed_register==0)expected_integer=0;
  if(retire0.valid&&retire0.fp_write&&retire0.fd==observed_register)expected_fp=retire0.fd_data;
  if(retire1.valid&&retire1.fp_write&&retire1.fd==observed_register)expected_fp=retire1.fd_data;
  bad_effects|=dut.x_d[observed_register]!=expected_integer||dut.f_d[observed_register]!=expected_fp;
  current_rank=5'(dut.count_q)*4+(dut.q[dut.head_q].done?0:dut.q[dut.head_q].launched?1:dut.q[dut.head_q].issued?2:3);
  next_rank=5'(dut.count_d)*4+(dut.d[dut.head_d].done?0:dut.d[dut.head_d].launched?1:dut.d[dut.head_d].issued?2:3);
  if(dut.count_q==0)current_rank=0;
  if(dut.count_d==0)next_rank=0;
  head_service=0;
  if(dut.count_q!=0)begin
   if(dut.q[dut.head_q].done)head_service=commit;
   else if(dut.q[dut.head_q].launched)begin
    for(int r=0;r<5;r++)if(response[r].valid&&result_ready[r]&&response[r].token==dut.q[dut.head_q].token)head_service=1;
   end else if(dut.q[dut.head_q].issued)begin
    for(int p=0;p<5;p++)if(dut.hold_q[p].valid&&dut.hold_q[p].token==dut.q[dut.head_q].token&&unit_ready[p])head_service=1;
   end else begin
    for(int p=0;p<5;p++)if(compatible_unit(p,dut.q[dut.head_q].uop.kind)&&(!dut.hold_q[p].valid||unit_ready[p]))head_service=1;
   end
  end
  safe_round_robin=1;
  for(int p=0;p<5;p++)if(response[p].valid&&!result_ready[p])safe_round_robin&=rr_distance(dut.result_rr_d,p)<rr_distance(dut.result_rr_q,p);
  safe_holds=1;
  for(int p=0;p<5;p++)begin
   logic surviving,created_match;
   surviving=0;created_match=0;
   for(int i=0;i<2;i++)if(dut.d[i].valid&&dut.d[i].token==dut.hold_q[p].token)surviving=1;
   if(dut.hold_q[p].valid&&!unit_ready[p]&&surviving)safe_holds&=dut.hold_d[p]==dut.hold_q[p];
   if(dut.hold_d[p].valid)begin
    if(dut.hold_q[p].valid&&dut.hold_q[p].token==dut.hold_d[p].token)safe_holds&=dut.hold_q[p]==dut.hold_d[p];
    else begin
     for(int i=0;i<2;i++)if(dut.d[i].valid&&dut.d[i].token==dut.hold_d[p].token&&dut.d[i].uop==dut.hold_d[p].uop&&dut.d[i].operand==dut.hold_d[p].operand&&dut.d[i].source_token==dut.hold_d[p].source_token&&compatible_unit(p,dut.d[i].uop.kind)&&(p!=FU_SERIAL||i==int'(dut.head_d)))created_match=1;
     safe_holds&=created_match;
    end
   end
  end
  head_ready=dut.count_q==0||dut.q[dut.head_q].ready==7;
  stable_identity=1;
  for(int i=0;i<2;i++)for(int j=0;j<2;j++)if(dut.q[i].valid&&dut.d[j].valid&&dut.q[i].token==dut.d[j].token)
   stable_identity&=dut.q[i].uop==dut.d[j].uop&&dut.q[i].source_token==dut.d[j].source_token&&(!dut.q[i].issued||dut.d[j].issued)&&(!dut.q[i].launched||dut.d[j].launched)&&(!dut.q[i].done||dut.d[j].done);
  safe_birth=1;
  for(int i=0;i<2;i++)if(dut.d[i].valid&&dut.d[i].token>=dut.token_q)for(int s=0;s<3;s++)begin
   logic [63:0] expected_tag,expected_value;logic expected_ready;
   expected_tag=0;expected_value=0;expected_ready=1;
   if(dut.d[i].uop.source_used[s])begin
    if(dut.d[i].uop.source_fp[s])expected_value=dut.f_d[dut.d[i].uop.source_reg[s]];
    else if(dut.d[i].uop.source_reg[s]!=0)expected_value=dut.x_d[dut.d[i].uop.source_reg[s]];
    for(int j=0;j<2;j++)if(dut.d[j].valid&&dut.d[j].token<dut.d[i].token&&dut.d[j].uop.destination_valid&&
       dut.d[j].uop.destination_fp==dut.d[i].uop.source_fp[s]&&dut.d[j].uop.destination==dut.d[i].uop.source_reg[s]&&
       (dut.d[j].uop.destination_fp||dut.d[j].uop.destination!=0))begin
      expected_tag=dut.d[j].token;expected_ready=dut.d[j].done;
      if(dut.d[j].done)expected_value=dut.d[j].result.value;
    end
   end
   safe_birth&=dut.d[i].source_token[s]==expected_tag&&dut.d[i].ready[s]==expected_ready;
   if(expected_ready)safe_birth&=dut.d[i].operand[s]==expected_value;
  end
  property_checks='1;
  property_checks[0]=!bad_operands;
  property_checks[1]=!bad_effects;
  property_checks[2]=allocation[0].valid||allocation[1].valid||next_rank<=current_rank;
  property_checks[3]=allocation[0].valid||allocation[1].valid||dut.count_q==0||!head_service||next_rank<current_rank;
  property_checks[4]=safe_round_robin;
  property_checks[5]=safe_holds;
  property_checks[6]=head_ready;
  property_checks[7]=dut.x_d[0]==0;
  property_checks[8]=safe_birth;
  property_checks[9]=stable_identity;
  property_checks[10]=!dut.hold_d[FU_SERIAL].valid||(dut.count_d!=0&&dut.hold_d[FU_SERIAL].token==dut.d[dut.head_d].token);
  property_checks[11]=!issue[FU_SERIAL].valid||(dut.count_q!=0&&issue[FU_SERIAL].token==dut.q[dut.head_q].token);
  bad=property_select<22?!next_fragments[property_select]:!property_checks[property_select-22];
  if(BASE)bad=rst&&!current_invariant;
  assert(!bad);
  witness[0]=dut.count_q==2&&!dut.q[dut.head_q].done&&dut.q[!dut.head_q].done;
  witness[1]=retire0.valid&&retire0.trap;
  witness[2]=dut.count_q!=0&&next_rank<current_rank;
  witness[3]=allocation[1].valid;
  witness[4]=retire1.valid;
 end
endmodule
