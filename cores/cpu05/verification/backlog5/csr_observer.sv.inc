  logic seen=0;
  always_ff @(posedge clk_i)begin
    seen<=1;
    if(!rst_ni)begin proof_bad<=0;proof_witness<=0;end
    else begin
      proof_bad<=0;
      if(seen&&$past(rst_ni))begin
        for(int k=0;k<PMP_ENTRIES;k++)begin
          if($past(q.pmpcfg[k][7])&&q.pmpcfg[k]!=$past(q.pmpcfg[k]))proof_bad[0]<=1;
          if($past(q.pmpcfg[k][7]||(k<15&&q.pmpcfg[(k+1)%16][7]&&q.pmpcfg[(k+1)%16][4:3]==1))&&q.pmpaddr[k]!=$past(q.pmpaddr[k]))proof_bad[0]<=1;
        end
        if($past(trap_i))begin
          if(q.privilege!=$past(delegated?PRIV_S:PRIV_M))proof_bad[1]<=1;
          if($past(delegated))begin
            if(q.sepc!=($past(trap_pc_i)&~64'd1)||q.scause!={$past(trap_interrupt_i),$past(trap_cause_i[62:0])}||q.stval!=$past(trap_value_i))proof_bad[1]<=1;
            if(q.mstatus[1]!=0||q.mstatus[5]!=$past(q.mstatus[1])||q.mstatus[8]!=$past(q.privilege==PRIV_S))proof_bad[1]<=1;
          end else begin
            if(q.mepc!=($past(trap_pc_i)&~64'd1)||q.mcause!={$past(trap_interrupt_i),$past(trap_cause_i[62:0])}||q.mtval!=$past(trap_value_i))proof_bad[1]<=1;
            if(q.mstatus[3]!=0||q.mstatus[7]!=$past(q.mstatus[3])||q.mstatus[12:11]!=$past(q.privilege))proof_bad[1]<=1;
          end
        end else if($past(mret_i))begin
          if(q.privilege!=$past(q.mstatus[12:11])||q.mstatus[3]!=$past(q.mstatus[7])||!q.mstatus[7]||q.mstatus[12:11]!=0)proof_bad[2]<=1;
          if($past(q.mstatus[12:11]!=PRIV_M)&&q.mstatus[17])proof_bad[2]<=1;
        end else if($past(sret_i))begin
          if(q.privilege!=$past(q.mstatus[8]?PRIV_S:PRIV_U)||q.mstatus[1]!=$past(q.mstatus[5])||!q.mstatus[5]||q.mstatus[8]||q.mstatus[17])proof_bad[2]<=1;
        end
        if($past(commit_i&&write_i&&illegal_o&&!trap_i&&!mret_i&&!sret_i))begin
          if(q.satp!=$past(q.satp)||q.pmpcfg!=$past(q.pmpcfg)||q.pmpaddr!=$past(q.pmpaddr)||q.privilege!=$past(q.privilege))proof_bad[3]<=1;
        end
      end
      if((read_i||write_i)&&q.privilege<addr_i[9:8]&&!illegal_o)proof_bad[3]<=1;
      if(write_i&&addr_i[11:10]==3&&!illegal_o)proof_bad[3]<=1;
      proof_witness[0]<=proof_witness[0]||q.pmpcfg[0][7]&&commit_i&&write_i&&addr_i==12'h3a0;
      proof_witness[1]<=proof_witness[1]||q.pmpcfg[1][7]&&q.pmpcfg[1][4:3]==1&&commit_i&&write_i&&addr_i==12'h3b0;
      proof_witness[2]<=proof_witness[2]||trap_i&&!delegated&&!trap_interrupt_i;
      proof_witness[3]<=proof_witness[3]||trap_i&&delegated&&!trap_interrupt_i;
      proof_witness[4]<=proof_witness[4]||trap_i&&!delegated&&trap_interrupt_i;
      proof_witness[5]<=proof_witness[5]||trap_i&&delegated&&trap_interrupt_i;
      proof_witness[6]<=proof_witness[6]||mret_i&&q.privilege==PRIV_M;
      proof_witness[7]<=proof_witness[7]||sret_i&&q.privilege==PRIV_S;
      proof_witness[8]<=proof_witness[8]||commit_i&&write_i&&illegal_o;
      proof_witness[9]<=proof_witness[9]||rst_ni&&q.privilege==PRIV_U;
    end
  end
