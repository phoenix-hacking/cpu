  logic seen=0;
  logic active;
  logic [7:0] age;
  logic [2:0] req_wait,rsp_wait;
  always_ff @(posedge clk_i)begin
    seen<=1;
    if(!rst_ni)begin proof_bad<=0;proof_witness<=0;active<=0;age<=0;req_wait<=0;rsp_wait<=0;end
    else begin
      proof_bad<=0;
      if(valid_i&&ready_o)begin active<=1;age<=0;end
      else if(valid_o)begin active<=0;age<=0;end
      else if(active&&age<255)age<=age+1;
      if(active!=(state==SEND||state==WAIT_RSP||state==DONE))begin
        if(!(state==DONE&&!active))proof_bad[0]<=1;
      end
      if(mem_valid_o&&!pmp_allow)proof_bad[0]<=1;
      if(seen&&$past(rst_ni))begin
        if($past(sfence_i))for(int k=0;k<8;k++)if(itlb[k].valid||dtlb[k].valid)proof_bad[1]<=1;
        if($past(state==WAIT_RSP&&mem_valid_i&&(sfence_i||walk_epoch!=epoch)))begin
          if(state!=SEND||level!=2||restarts_o!=$past(restarts_o)+1)proof_bad[1]<=1;
        end
        for(int k=0;k<8;k++)begin
          if(itlb[k]!=$past(itlb[k])&&!$past(sfence_i))begin
            if(!$past(state==WAIT_RSP&&mem_valid_i&&!mem_rsp_i.error&&walk_epoch==epoch&&!invalid_pte&&(pte[1]||pte[3])&&permission&&!misaligned&&saved_execute&&next_i==k))proof_bad[2]<=1;
          end
          if(dtlb[k]!=$past(dtlb[k])&&!$past(sfence_i))begin
            if(!$past(state==WAIT_RSP&&mem_valid_i&&!mem_rsp_i.error&&walk_epoch==epoch&&!invalid_pte&&(pte[1]||pte[3])&&permission&&!misaligned&&!saved_execute&&next_d==k))proof_bad[2]<=1;
          end
        end
        if($past(state==WAIT_RSP&&mem_valid_i&&!sfence_i&&walk_epoch==epoch&&(mem_rsp_i.error||invalid_pte||((pte[1]||pte[3])&&(!permission||misaligned)))))begin
          if(!valid_o||!fault_o)proof_bad[3]<=1;
        end
        if($past(state==IDLE&&valid_i&&privilege_i!=PRIV_M&&csr_i.satp[63:60]==8&&hit&&!permitted(hit_entry.flags,privilege_i,store_i,execute_i,csr_i.mstatus[18],csr_i.mstatus[19])))begin
          if(!valid_o||!fault_o)proof_bad[3]<=1;
        end
        if($past(valid_o&&!ready_i)&&(!valid_o||pa_o!=$past(pa_o)||fault_o!=$past(fault_o)||cause_o!=$past(cause_o)))proof_bad[4]<=1;
      end
      req_wait<=mem_valid_o&&!mem_ready_i?req_wait+1:0;
      rsp_wait<=mem_ready_o&&!mem_valid_i?rsp_wait+1:0;
`ifdef BOUNDED_FAIRNESS
      if(state!=IDLE)assume(!sfence_i);
      if(req_wait>2||rsp_wait>2)proof_bad[5]<=1;
      if(req_wait==2)assume(mem_ready_i);
      if(rsp_wait==2)assume(mem_valid_i);
      if(active&&age>25)proof_bad[5]<=1;
`endif
      proof_witness[0]<=proof_witness[0]||valid_i&&ready_o;
      proof_witness[1]<=proof_witness[1]||state==WAIT_RSP&&mem_valid_i&&walk_epoch!=epoch;
      proof_witness[2]<=proof_witness[2]||state==WAIT_RSP&&mem_valid_i&&sfence_i;
      proof_witness[3]<=proof_witness[3]||state==WAIT_RSP&&mem_valid_i&&permission&&!misaligned&&!invalid_pte&&!mem_rsp_i.error&&(pte[1]||pte[3]);
      proof_witness[4]<=proof_witness[4]||state==IDLE&&valid_i&&hit;
      proof_witness[5]<=proof_witness[5]||state==WAIT_RSP&&mem_valid_i&&!permission;
      proof_witness[6]<=proof_witness[6]||state==SEND&&!pmp_allow;
      proof_witness[7]<=proof_witness[7]||valid_o&&!ready_i;
      proof_witness[8]<=proof_witness[8]||state==WAIT_RSP&&level==0;
    end
  end
