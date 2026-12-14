  // CPU5 is the unpaired wrapper. Arithmetic/CSR/translation helper results
  // are conservative symbolic cutpoints, never hard-coded success values.
  logic formal_seen=0;
  always_ff @(posedge clk_i)begin
    formal_seen<=1;
    if(!formal_seen)assume(!rst_ni);
    assume(!pair_allow_i);assume(!pred_valid_i);
    if(!rst_ni)begin proof_bad<=0;proof_witness<=0;end
    else begin
      proof_bad<=0;
      if(pair_q||event1.valid||retire1_o.valid||pred_inflight)proof_bad[0]<=1;
      if(state==COMMIT&&(!event0.valid||event0.order!=order_q||event0.pc!=pc))proof_bad[1]<=1;
      if(state==COMMIT&&event0.rd_write&&event0.rd==0)proof_bad[3]<=1;
      if(access_kind==DATA&&(state==XREQ||state==XWAIT||state==SEND||state==WAIT_RSP))begin
        if(!event0.valid||event0.order!=order_q||event0.pc!=pc||event0.rd!=decoded0[11:7])proof_bad[1]<=1;
        if(event0.rd_write&&event0.rd==0)proof_bad[3]<=1;
      end

      if(state==TRAP&&(csr_commit||retire_count!=0||!reservation_clear_o))proof_bad[2]<=1;
      if(x[0]!=0)proof_bad[3]<=1;
      if(formal_seen&&$past(rst_ni))begin
        if($past(state==XWAIT&&xlate_result&&(xlate_fault||!pmp_allow)&&access_kind!=PREFETCH))begin
          if(state!=TRAP||trap_value_q!=$past(xlate_va)||trap_interrupt_q)proof_bad[2]<=1;
          if(trap_cause_q!=$past(xlate_fault?xlate_cause:(is_execute?64'd1:(is_store?64'd7:64'd5))))proof_bad[2]<=1;
        end
        if($past(state==WAIT_RSP&&rsp_valid_i&&rsp_i.error&&access_kind!=PREFETCH))begin
          if(state!=TRAP||trap_value_q!=$past(xlate_va)||trap_interrupt_q)proof_bad[2]<=1;
        end
        if($past(state==EXECUTE&&raw0_q[1:0]!=3&&illegal_c0))begin
          if(state!=TRAP||trap_cause_q!=2||trap_value_q!={32'b0,$past(raw0_q)}||trap_interrupt_q)proof_bad[2]<=1;
        end
        if($past(state==BOUNDARY&&irq_pending))begin
          if(state!=TRAP||trap_cause_q!=$past(irq_cause)||!trap_interrupt_q)proof_bad[2]<=1;
        end

        if($past(state==COMMIT))begin
          if(retire0_o!=$past(event0)||pc!=$past(event0.next_pc)||order_q!=$past(order_q)+1)proof_bad[1]<=1;
        end
        if($past(state==TRAP))begin
          if(!retire0_o.valid||!retire0_o.trap||retire1_o.valid||retire0_o.rd_write||retire0_o.fp_write||retire0_o.mem_valid)proof_bad[2]<=1;
          if(retire0_o.pc!=$past(pc)||retire0_o.order!=$past(order_q)||retire0_o.cause!={$past(trap_interrupt_q),$past(trap_cause_q[62:0])}||retire0_o.tval!=$past(trap_value_q))proof_bad[2]<=1;
          if(order_q!=$past(order_q)+1||word_valid||spec_valid||pred_inflight)proof_bad[2]<=1;
        end
        if(retire0_o.valid&&!$past(state==TRAP||state==COMMIT))proof_bad[1]<=1;
      end
      proof_witness[0]<=proof_witness[0]||retire0_o.valid&&!retire0_o.trap;
      proof_witness[1]<=proof_witness[1]||retire0_o.valid&&retire0_o.interrupt_taken;
      proof_witness[2]<=proof_witness[2]||state==WAIT_RSP&&access_kind==DATA&&rsp_valid_i&&rsp_i.error;
      proof_witness[3]<=proof_witness[3]||state==XWAIT&&xlate_result&&xlate_fault;
      proof_witness[4]<=proof_witness[4]||state==EXECUTE&&raw0_q[1:0]!=3&&illegal_c0;
      proof_witness[5]<=proof_witness[5]||retire0_o.valid&&retire0_o.mem_valid&&retire0_o.mem_write;
      proof_witness[6]<=proof_witness[6]||state==EXECUTE&&decoded0[6:0]==7'h73&&csr_illegal;
      proof_witness[7]<=proof_witness[7]||state==COMMIT&&return_m_q;
    end
  end
