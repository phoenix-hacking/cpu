  logic f_past,f_trap,f_return;
  logic [31:0] f_pc,f_cause,f_tval;
  csr_state_t f_previous;
  always_ff @(posedge clk_i) begin
    if(!rst_ni)begin f_past<=0;f_trap<=0;f_return<=0;f_pc<=0;f_cause<=0;f_tval<=0;f_previous<='0;end
    else begin
      f_past<=1;f_trap<=trap_valid_i;
      f_return<=!trap_valid_i&&mret_commit_i&&state_q.privilege==PRIV_M;
      f_pc<=trap_pc_i;f_cause<=trap_cause_i;f_tval<=trap_tval_i;f_previous<=state_q;
    end
  end
  always_comb begin
    proof_bad=0;
    for(integer e=0;e<PMP_ENTRIES;e=e+1)begin
      if(rst_ni&&f_past&&f_previous.pmpcfg[e][7])
        proof_bad[0]|=state_q.pmpcfg[e]!=f_previous.pmpcfg[e]||state_q.pmpaddr[e]!=f_previous.pmpaddr[e];
      if(e<PMP_ENTRIES-1)
        if(rst_ni&&f_past&&f_previous.pmpcfg[e+1][7]&&f_previous.pmpcfg[e+1][4:3]==1)
          proof_bad[0]|=state_q.pmpaddr[e]!=f_previous.pmpaddr[e];
      proof_bad[1]|=rst_ni&&(|state_q.pmpaddr[e][31:30]||state_q.pmpcfg[e][6:5]!=0||
        (!state_q.pmpcfg[e][0]&&state_q.pmpcfg[e][1]));
    end
    proof_bad[1]|=rst_ni&&((state_q.privilege!=PRIV_U&&state_q.privilege!=PRIV_M)||
      (state_q.mstatus[12:11]!=PRIV_U&&state_q.mstatus[12:11]!=PRIV_M)||
      (state_q.mstatus&~MSTATUS_MASK)!=0||state_q.mepc[0]);
    proof_bad[2]=rst_ni&&f_past&&f_trap&&
      (state_q.mepc!={f_pc[31:1],1'b0}||state_q.mcause!=f_cause||state_q.mtval!=f_tval||
       state_q.privilege!=PRIV_M||state_q.mstatus[12:11]!=f_previous.privilege||
       state_q.mstatus[7]!=f_previous.mstatus[3]||state_q.mstatus[3]);
    proof_bad[3]=rst_ni&&f_past&&f_return&&
      (state_q.privilege!=f_previous.mstatus[12:11]||state_q.mstatus[3]!=f_previous.mstatus[7]||
       !state_q.mstatus[7]||state_q.mstatus[12:11]!=PRIV_U||
       (f_previous.mstatus[12:11]!=PRIV_M&&state_q.mstatus[17]));
    proof_bad[4]=rst_ni&&(
      irq_wake_o!=((irq_external_i&&state_q.mie[11])||(irq_software_i&&state_q.mie[3])||(irq_timer_i&&state_q.mie[7]))||
      irq_pending_o!=(irq_wake_o&&(state_q.privilege==PRIV_U||state_q.mstatus[3]))||
      (irq_pending_o&&irq_external_i&&state_q.mie[11]&&irq_cause_o!=32'h8000000b)||
      (irq_pending_o&&!(irq_external_i&&state_q.mie[11])&&irq_software_i&&state_q.mie[3]&&irq_cause_o!=32'h80000003)||
      (irq_pending_o&&!(irq_external_i&&state_q.mie[11])&&!(irq_software_i&&state_q.mie[3])&&irq_cause_o!=32'h80000007));
    proof_witness=0;
    proof_witness[0]=rst_ni&&f_past;
    proof_witness[1]=rst_ni&&f_previous.pmpcfg[0][7]&&csr_addr_i==12'h3a0&&csr_source_i!=0;
    proof_witness[2]=rst_ni&&f_previous.pmpcfg[1][7]&&f_previous.pmpcfg[1][4:3]==1&&csr_addr_i==12'h3b0;
    proof_witness[3]=rst_ni&&f_trap&&f_previous.privilege==PRIV_U;
    proof_witness[4]=rst_ni&&f_trap&&f_previous.privilege==PRIV_M;
    proof_witness[5]=rst_ni&&f_return&&state_q.privilege==PRIV_U;
    proof_witness[6]=rst_ni&&f_return&&state_q.privilege==PRIV_M;
    proof_witness[7]=rst_ni&&irq_pending_o&&irq_cause_o==32'h8000000b;
    proof_witness[8]=rst_ni&&irq_pending_o&&irq_cause_o==32'h80000003;
    proof_witness[9]=rst_ni&&irq_pending_o&&irq_cause_o==32'h80000007;
    proof_witness[10]=rst_ni&&f_trap&&f_cause[31];
    proof_witness[11]=rst_ni&&csr_valid_i&&csr_write_i&&csr_commit_i&&csr_illegal_o;
  end
