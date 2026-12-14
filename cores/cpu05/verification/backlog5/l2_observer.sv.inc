  // Read-only reduced-model observer: the complete production cache, two lines.
  logic seen=0;
  logic client_owner;
  logic [15:0] client_id;
  logic [7:0] client_age;
  logic [2:0] request_wait,response_wait,consumer_wait;
  logic [63:0] formal_atomic,formal_expected;
  always_comb begin
    logic [63:0] operand,old;
    logic [31:0] ow,nw;
    old=old_word;operand=req_q.wdata;formal_atomic=0;
    ow=req_q.addr[2]?old_word[63:32]:old_word[31:0];
    nw=req_q.addr[2]?req_q.wdata[63:32]:req_q.wdata[31:0];
    if(req_q.size==2)begin
      case(req_q.amo)
        1:formal_atomic={32'b0,nw};0:formal_atomic={32'b0,ow+nw};4:formal_atomic={32'b0,ow^nw};
        8:formal_atomic={32'b0,ow|nw};12:formal_atomic={32'b0,ow&nw};
        16:formal_atomic={32'b0,$signed(ow)<$signed(nw)?ow:nw};
        20:formal_atomic={32'b0,$signed(ow)>$signed(nw)?ow:nw};
        24:formal_atomic={32'b0,ow<nw?ow:nw};28:formal_atomic={32'b0,ow>nw?ow:nw};
        default:formal_atomic={32'b0,ow};
      endcase
    end else begin
      case(req_q.amo)
        1:formal_atomic=operand;0:formal_atomic=old+operand;4:formal_atomic=old^operand;
        8:formal_atomic=old|operand;12:formal_atomic=old&operand;
        16:formal_atomic=$signed(old)<$signed(operand)?old:operand;
        20:formal_atomic=$signed(old)>$signed(operand)?old:operand;
        24:formal_atomic=old<operand?old:operand;28:formal_atomic=old>operand?old:operand;
        default:formal_atomic=old;
      endcase
    end
    formal_expected=old_word;
    if(req_q.kind==MEM_AMO)begin
      if(req_q.size==2)begin
        if(req_q.addr[2])formal_expected[63:32]=formal_atomic[31:0];
        else formal_expected[31:0]=formal_atomic[31:0];
      end else formal_expected=formal_atomic;
    end else for(int b=0;b<8;b++)if(req_q.wstrb[b])formal_expected[8*b+:8]=req_q.wdata[8*b+:8];
  end
  always_ff @(posedge clk_i)begin
    seen<=1;
    if(!rst_ni)begin
      proof_bad<=0;proof_witness<=0;client_owner<=0;client_id<=0;client_age<=0;
      request_wait<=0;response_wait<=0;consumer_wait<=0;
    end else begin
      proof_bad<=0;
      if(req_valid_i&&req_ready_o)begin client_owner<=1;client_id<=req_i.id;client_age<=0;end
      else if(rsp_valid_o&&rsp_ready_i)begin client_owner<=0;client_age<=0;end
      else if(client_owner&&client_age<255)client_age<=client_age+1;
      // State/owner correspondence strengthens induction, never restricts the DUT.
      if(state_q>FLUSH_SCAN)proof_bad[0]<=1;
      if(flushing_q&&!(state_q inside {WB_REQ,WB_WAIT,FLUSH_SCAN}))proof_bad[0]<=1;
      if(state_q==FLUSH_SCAN&&!flushing_q)proof_bad[0]<=1;
      if(client_owner&&(req_q.id!=client_id||rsp_q.id!=client_id))proof_bad[0]<=1;
      if(client_owner!=(state_q!=IDLE&&state_q!=FLUSH_SCAN&&!flushing_q))proof_bad[0]<=1;
      if(rsp_valid_o&&(!client_owner||rsp_o.id!=client_id))proof_bad[0]<=1;
      if(req_ready_o&&client_owner)proof_bad[0]<=1;
      if(state_q==WB_REQ||state_q==WB_WAIT)begin
        if(!victim_q.valid||!victim_q.dirty||!lines_q[index_q].valid||!lines_q[index_q].dirty)proof_bad[4]<=1;
      end
      if(seen&&$past(rst_ni))begin
        if($past(mem_req_valid_o&&!mem_req_ready_i)&&(!mem_req_valid_o||mem_req_o!=$past(mem_req_o)))proof_bad[1]<=1;
        if($past(rsp_valid_o&&!rsp_ready_i)&&(!rsp_valid_o||rsp_o!=$past(rsp_o)))proof_bad[1]<=1;
        if($past(state_q==EXECUTE))begin
          if(!rsp_valid_o||rsp_o.rdata!=$past(old_word))proof_bad[2]<=1;
          if(rsp_o.sc_success!=$past(req_q.kind==MEM_SC&&reservation_valid_q&&!reservation_clear_i&&reservation_addr_q==req_q.addr&&reservation_size_q==req_q.size))proof_bad[3]<=1;
          if($past(write_access))begin
            if((($past(req_q.addr[3]))?lines_q[$past(index_q)].data[127:64]:lines_q[$past(index_q)].data[63:0])!=$past(formal_expected))proof_bad[2]<=1;
            if(!lines_q[$past(index_q)].dirty)proof_bad[2]<=1;
          end else if(lines_q[$past(index_q)].data!=$past(lines_q[index_q].data))proof_bad[2]<=1;
          if($past(req_q.kind==MEM_SC)&&reservation_valid_q)proof_bad[3]<=1;
          if($past(req_q.kind==MEM_LR&&!reservation_clear_i)&&(!reservation_valid_q||reservation_addr_q!=$past(req_q.addr)||reservation_size_q!=$past(req_q.size)))proof_bad[3]<=1;
        end
        if($past(reservation_clear_i)&&reservation_valid_q)proof_bad[3]<=1;
        if($past(state_q==CHECK&&req_q.kind==MEM_SC&&!sc_ok)&&!rsp_o.error&&rsp_o.sc_success)proof_bad[3]<=1;
        if($past(state_q==WB_WAIT&&mem_rsp_valid_i&&mem_rsp_i.error))begin
          if(lines_q[$past(index_q)].data!=$past(lines_q[index_q].data)||!lines_q[$past(index_q)].dirty)proof_bad[4]<=1;
        end
      end
      request_wait<=mem_req_valid_o&&!mem_req_ready_i?request_wait+1:0;
      response_wait<=mem_rsp_ready_o&&!mem_rsp_valid_i?response_wait+1:0;
      consumer_wait<=rsp_valid_o&&!rsp_ready_i?consumer_wait+1:0;
`ifdef BOUNDED_FAIRNESS
      assume(!flush_i);
      if(request_wait>2||response_wait>2||consumer_wait>2)proof_bad[5]<=1;
      if(request_wait==2)assume(mem_req_ready_i);
      if(response_wait==2)assume(mem_rsp_valid_i);
      if(consumer_wait==2)assume(rsp_ready_i);
      if(client_owner&&client_age>31)proof_bad[5]<=1;
`endif
      // The single endpoint owns exactly the response being awaited. Data and
      // errors remain symbolic; no success/fault outcome is assumed away.
      if(mem_rsp_valid_i&&mem_rsp_ready_o)begin assume(mem_rsp_i.id==mem_req_o.id);assume(!mem_rsp_i.sc_success);end
      proof_witness[0]<=proof_witness[0]||req_valid_i&&req_ready_o;
      proof_witness[1]<=proof_witness[1]||state_q==EXECUTE&&req_q.kind==MEM_LR;
      proof_witness[2]<=proof_witness[2]||rsp_valid_o&&rsp_o.sc_success;
      proof_witness[3]<=proof_witness[3]||rsp_valid_o&&req_q.kind==MEM_SC&&!rsp_o.sc_success;
      proof_witness[4]<=proof_witness[4]||state_q==EXECUTE&&req_q.kind==MEM_AMO;
      proof_witness[5]<=proof_witness[5]||state_q==EXECUTE&&req_q.kind==MEM_AMO&&req_q.size==2;
      proof_witness[6]<=proof_witness[6]||state_q==WB_WAIT&&mem_rsp_valid_i&&mem_rsp_i.error;
      proof_witness[7]<=proof_witness[7]||mem_req_valid_o&&!mem_req_ready_i;
      proof_witness[8]<=proof_witness[8]||rsp_valid_o&&!rsp_ready_i;
      proof_witness[9]<=proof_witness[9]||reservation_valid_q&&reservation_clear_i;
      proof_witness[10]<=proof_witness[10]||client_owner&&client_age>=8;
    end
  end
