module cpu06_backlog5_coherence(input logic clk,
 input logic[1:0] offered,ready,pause,store,line,word_select,
 input logic[63:0] data[2],input logic[7:0] mask[2]);
 import cpu05_pkg::*;import cpu06_pkg::*;
 logic rst=0;always_ff @(posedge clk)rst<=1;
 mem_req_t request[2],mem_req;mem_rsp_t response[2];
 logic[1:0] accept,valid;logic mem_valid,mem_rsp_ready;
 cache_entry_t caches[2][2];coherence_event_t event_;
 logic[1:0] pause_count[2],ready_count[2];
 logic[63:0] latest[4];logic owned;logic past_valid=0;logic[8:0] rank;
 logic[1:0] owner;mem_req_t accepted;
 logic[63:0] response_old,response_new;
 logic[15:0] covers;
`ifdef BACKLOG5_WITNESS
 // Directed antecedent witnesses only. The safety/induction campaigns compile
 // without this block and leave every request/data/mask/handshake input free.
 logic[3:0] witness_phase=0;logic[7:0] witness_clock=0;logic witness_held=0;
 always_ff @(posedge clk)begin
  if(!rst)begin witness_phase<=0;witness_clock<=0;witness_held<=0;end
  else begin
   witness_clock<=witness_clock+1'b1;
   if(event_.valid&&witness_phase<7)witness_phase<=witness_phase+1'b1;
   assume(offered==(witness_phase==1?2'b10:2'b01));
   assume(store==(witness_phase inside {0,2,4,6}?2'b11:2'b00));
   assume(line==(witness_phase>=4?2'b11:2'b00));assume(word_select==0);
   assume(data[0]==64'h123456789abcdef0&&data[1]==64'h0fedcba987654321);
   assume(mask[0]==8'h55&&mask[1]==8'haa);
   if(|valid)witness_held<=1;
   assume(ready==((|valid)&&!witness_held?2'b00:2'b11));
   assume(pause==(witness_clock%3==0?2'b11:2'b00));
   assume(dut.shared_l2.release_response);
  end
 end
`endif
 always_comb for(int h=0;h<2;h++)begin
  request[h]='0;request[h].addr=64'h80000000|(64'(line[h])<<4)|(64'(word_select[h])<<3);
  request[h].size=3;request[h].kind=store[h]?MEM_WRITE:MEM_READ;
  request[h].wdata=data[h];request[h].wstrb=store[h]?mask[h]:0;
  request[h].id=16'(h);
 end
 cpu06_fabric #(.L1_LINES(2),.L2_LINES(2)) dut(
  .clk_i(clk),.rst_ni(rst),.req_valid_i(offered),.req_ready_o(accept),.req_i(request),
  .rsp_valid_o(valid),.rsp_ready_i(ready),.rsp_o(response),.reservation_clear_i(2'b00),
  .quiesce_i(2'b00),.snoop_pause_i(pause),.dma_req_valid_i(1'b0),.dma_req_i('0),.dma_rsp_ready_i(1'b1),
  .mem_req_valid_o(mem_valid),.mem_req_ready_i(1'b1),.mem_req_o(mem_req),
  .mem_rsp_valid_i(1'b0),.mem_rsp_ready_o(mem_rsp_ready),.mem_rsp_i('0),.event_o(event_),.cache_o(caches));
 always_comb begin
  case(dut.state_q)
   0:rank=0;
   1:rank=160;
   2:rank=155;
   3:rank=153-9'(pause_count[dut.hart_q]);
   4:rank=130;
   5:rank=129-9'(pause_count[dut.hart_q]);
   6:rank=100;
   7:rank=99-9'(pause_count[!dut.hart_q]);
   8:rank=50;
   9:rank=49-9'(pause_count[!dut.hart_q]);
   10:rank=20;
   11:rank=19;
   12:rank=18-9'(pause_count[dut.hart_q]);
   13,14:begin
    case(dut.return_q)
     4:rank=130;
     8:rank=50;
     default:rank=20;
    endcase
    rank=rank+(dut.transfer_beat_q?9'd8:9'd16);
    if(dut.state_q==14)rank=rank-1-9'(dut.shared_l2.age);
   end
   17:rank=5-9'(ready_count[dut.hart_q]);
   default:rank=200;
  endcase
 end
 always_ff @(posedge clk)begin
  past_valid<=1;
  if(rst)begin
   assert(owned==(dut.state_q!=0));
   assert(dut.state_q inside {0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,17});
   assert(rank<=160);
   assert(!dut.quiescing_q);
   if(owned)begin
    assert(dut.req_q==accepted);assert(dut.master_q==owner);
    assert(dut.rsp_q.id==accepted.id);
    assert(accepted.id==16'(owner));
    assert(dut.master_q<2&&dut.hart_q==dut.master_q[0]);
    assert(dut.req_q.addr[63:5]==(64'h80000000>>5));
    assert(dut.req_q.size==3&&dut.req_q.kind inside {MEM_READ,MEM_WRITE});
   end
   assert(!(dut.state_q inside {4,5}));
   if(dut.state_q inside {13,14})assert(dut.return_q inside {8,10});
   if(dut.state_q inside {2,3})assert(!dut.own_hit_q&&!dut.peer_hit_q);
   if(dut.state_q inside {6,7})assert(!dut.peer_hit_q);
   if(dut.state_q inside {6,7,8,9,10,11,12,13,14})begin
    assert(dut.own_hit_q==(caches[dut.hart_q][dut.req_q.addr[4]].state!=MSI_I));
    if(dut.own_hit_q)assert(dut.own_state_q==caches[dut.hart_q][dut.req_q.addr[4]].state);
   end
   if((dut.state_q inside {8,9})||((dut.state_q inside {13,14})&&dut.return_q==8))
    assert(dut.peer_hit_q&&caches[!dut.hart_q][dut.req_q.addr[4]].state!=MSI_I);
   if(dut.state_q inside {10,11,12})begin
    if(dut.do_write)assert(caches[!dut.hart_q][dut.req_q.addr[4]].state==MSI_I);
    else assert(caches[!dut.hart_q][dut.req_q.addr[4]].state!=MSI_M);
   end
   if((dut.own_hit_q||dut.peer_hit_q)&&(dut.state_q inside {6,7,8,9,10,11,12,13,14}))
    assert(dut.line_q=={latest[2*int'(dut.req_q.addr[4])+1],latest[2*int'(dut.req_q.addr[4])]});
   if(dut.state_q inside {13,14})begin
    assert(dut.transfer_write_q==(dut.return_q==8));
    if(dut.return_q==8)assert(dut.peer_hit_q);
    assert(dut.transfer_base_q=={dut.req_q.addr[63:4],4'b0});
    if(dut.transfer_write_q)begin
     assert(dut.transfer_line_q=={latest[2*int'(dut.req_q.addr[4])+1],latest[2*int'(dut.req_q.addr[4])]});
     if(dut.transfer_beat_q||dut.state_q==14)
      assert(dut.shared_l2.words[2*int'(dut.req_q.addr[4])]==latest[2*int'(dut.req_q.addr[4])]);
     if(dut.transfer_beat_q&&dut.state_q==14)
      assert(dut.shared_l2.words[2*int'(dut.req_q.addr[4])+1]==latest[2*int'(dut.req_q.addr[4])+1]);
    end
    else begin
     assert(!dut.own_hit_q&&!dut.peer_hit_q);
     assert(caches[0][dut.req_q.addr[4]].state==MSI_I&&caches[1][dut.req_q.addr[4]].state==MSI_I);
     if(dut.transfer_beat_q)assert(dut.line_q[63:0]==latest[2*int'(dut.req_q.addr[4])]);
    end
   end
   if((dut.state_q inside {6,7})&&!dut.own_hit_q)assert(caches[dut.hart_q][dut.req_q.addr[4]].state==MSI_I);
   if(dut.state_q inside {8,9})begin
    assert(dut.shared_l2.words[2*int'(dut.req_q.addr[4])]==latest[2*int'(dut.req_q.addr[4])]);
    assert(dut.shared_l2.words[2*int'(dut.req_q.addr[4])+1]==latest[2*int'(dut.req_q.addr[4])+1]);
   end
   if(dut.state_q inside {13,14})assert(dut.return_q inside {4,8,10});
   if(dut.state_q==14)begin
    assert(dut.shared_l2.busy);
    assert(dut.shared_l2.held==dut.l2_req);
    assert(dut.shared_l2.held.addr==(dut.transfer_base_q+(dut.transfer_beat_q?64'd8:64'd0)));
    assert(dut.shared_l2.held.kind==(dut.transfer_write_q?MEM_WRITE:MEM_READ));
    assert(dut.shared_l2.held.id==dut.l2_id_q);
    assert(dut.shared_l2.answer.id==dut.shared_l2.held.id&&!dut.shared_l2.answer.error);
   end
   else assert(!dut.shared_l2.busy);
   if(dut.shared_l2.available)assert(dut.shared_l2.busy);
   assert(dut.shared_l2.age<=3);
   if(dut.shared_l2.busy&&dut.shared_l2.held.kind==MEM_READ)
     assert(dut.shared_l2.answer.rdata==dut.shared_l2.words[dut.shared_l2.held.addr[4:3]]);
   for(int h=0;h<2;h++)begin assert(pause_count[h]<=2);assert(ready_count[h]<=2);end
   if(past_valid&&$past(rst)&&$past(owned)&&owned)assert(rank<$past(rank));
  end
 end
 for(genvar h=0;h<2;h++)begin: l1_lemmas
  always_ff @(posedge clk)if(rst)begin
   assert(dut.private_caches[h].cache.busy_q==(
      ((dut.state_q inside {3,5,12})&&dut.hart_q==h)||
      ((dut.state_q inside {7,9})&&dut.hart_q!=h)));
   if(dut.private_caches[h].cache.busy_q)begin
    assert(dut.private_caches[h].cache.cmd_q.addr==dut.req_q.addr);
    if(dut.state_q inside {3,7})assert(dut.private_caches[h].cache.cmd_q.op==L1_PEEK);
    if(dut.state_q==9)assert(dut.private_caches[h].cache.cmd_q.op==(dut.do_write?L1_INVALIDATE:L1_SHARE));
    if(dut.state_q==12)begin
     assert(dut.private_caches[h].cache.cmd_q.data==dut.install_line_q);
     assert(dut.private_caches[h].cache.cmd_q.op==((dut.do_write||(dut.own_hit_q&&dut.own_state_q==MSI_M))?L1_INSTALL_M:L1_INSTALL_S));
    end
    assert(dut.private_caches[h].cache.rsp_q.entry==
       dut.private_caches[h].cache.entries_q[dut.private_caches[h].cache.cmd_q.addr[4]]);
    assert(dut.private_caches[h].cache.rsp_q.hit==(
       dut.private_caches[h].cache.rsp_q.entry.state!=MSI_I&&
       dut.private_caches[h].cache.rsp_q.entry.base=={dut.private_caches[h].cache.cmd_q.addr[63:4],4'b0}));
   end
  end
 end
 always_ff @(posedge clk)begin
  if(!rst)begin
   owned<=0;owner<=0;accepted<='0;covers<=0;response_old<=0;response_new<=0;
   for(int x=0;x<4;x++)latest[x]<=0;
   for(int h=0;h<2;h++)begin pause_count[h]<=0;ready_count[h]<=0;end
  end else begin
   for(int h=0;h<2;h++)begin
    assume(pause_count[h]<2||!pause[h]);assume(ready_count[h]<2||ready[h]);
    pause_count[h]<=pause[h]?pause_count[h]+1'b1:0;
    ready_count[h]<=ready[h]?0:ready_count[h]+1'b1;
   end
   if(|accept)begin
    assert(!owned);owned<=1;owner<=accept[0]?0:1;accepted<=accept[0]?request[0]:request[1];
   end
   if(|(valid&ready))begin assert(owned);owned<=0;end

   assert(accept!=2'b11&&valid!=2'b11);
   cover(event_.valid);
   cover(event_.valid&&event_.master==0);
   cover(event_.valid&&event_.master==1);
   cover(event_.valid&&event_.dirty_intervention);
   cover(event_.valid&&event_.invalidated);
   cover(event_.valid&&event_.l1_hit);
   cover(event_.valid&&event_.peer_hit);
   cover(event_.valid&&event_.request.kind==MEM_WRITE&&event_.request.wstrb!=8'hff);
   cover((|(valid&~ready)));
   cover(pause!=0&&dut.l1_rsp_valid!=0);
   if(event_.valid)begin
    assert(owned&&event_.master==owner&&event_.request==accepted&&!event_.response.error);
    assert(event_.response.rdata==response_old&&event_.old_word==response_old&&event_.new_word==response_new);
    covers[0]<=1;covers[1+int'(event_.master)]<=1;
    if(event_.dirty_intervention)covers[3]<=1;
    if(event_.invalidated)covers[4]<=1;
    if(event_.l1_hit)covers[5]<=1;
    if(event_.peer_hit)covers[6]<=1;
   end
   if(dut.state_q==5'd12&&dut.l1_rsp_valid[dut.hart_q]&&dut.l1_rsp_ready[dut.hart_q])begin
    assert(dut.old_word==latest[dut.req_q.addr[4:3]]);
    response_old<=latest[dut.req_q.addr[4:3]];
    response_new<=latest[dut.req_q.addr[4:3]];
    if(dut.req_q.kind==MEM_WRITE)
     for(int b=0;b<8;b++)if(dut.req_q.wstrb[b])response_new[8*b+:8]<=dut.req_q.wdata[8*b+:8];
    if(dut.req_q.kind==MEM_WRITE)
     for(int b=0;b<8;b++)if(dut.req_q.wstrb[b])latest[dut.req_q.addr[4:3]][8*b+:8]<=dut.req_q.wdata[8*b+:8];
   end
   if(|valid)begin
    assert(response[owner].rdata==response_old&&!response[owner].error&&!response[owner].sc_success);
    assert(response[owner].id==accepted.id);
   end
   for(int a=0;a<2;a++)begin
    for(int h=0;h<2;h++)assert(caches[h][a].state inside {MSI_I,MSI_S,MSI_M});
    for(int h=0;h<2;h++)if(caches[h][a].state!=MSI_I)begin
     assert(caches[h][a].base==64'h80000000+64'(a*16));
     assert(caches[h][a].data=={latest[2*a+1],latest[2*a]});
    end
    if(caches[0][a].state!=MSI_I&&caches[1][a].state!=MSI_I)
     assert(caches[0][a].state==MSI_S&&caches[1][a].state==MSI_S);
    if(caches[0][a].state!=MSI_M&&caches[1][a].state!=MSI_M)begin
     assert(dut.shared_l2.words[2*a]==latest[2*a]);
     assert(dut.shared_l2.words[2*a+1]==latest[2*a+1]);
    end
   end
   if(dut.state_q==5'd10)assert(dut.line_q=={latest[2*int'(dut.req_q.addr[4])+1],latest[2*int'(dut.req_q.addr[4])]});
   if(dut.state_q inside {5'd11,5'd12})begin
    for(int b=0;b<16;b++)begin
     if(dut.req_q.kind==MEM_WRITE&&b/8==int'(dut.req_q.addr[3])&&dut.req_q.wstrb[b%8])
      assert(dut.install_line_q[8*b+:8]==dut.req_q.wdata[8*(b%8)+:8]);
     else assert(dut.install_line_q[8*b+:8]==latest[2*int'(dut.req_q.addr[4])+b/8][8*(b%8)+:8]);
    end
   end
  end
 end
endmodule
