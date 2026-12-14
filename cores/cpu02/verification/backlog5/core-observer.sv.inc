  // Read-only observer of the production five-stage pipeline. Endpoint inputs
  // remain arbitrary. Progress-only fairness is below; safety has no fairness.
  logic f_past;
  logic f_iheld, f_dheld, f_ifhold, f_idhold, f_exhold, f_memhold;
  logic [31:0] f_iaddr;
  logic [68:0] f_dpayload;
  fetch_stage_t f_if, f_id;
  execute_stage_t f_ex;
  memory_stage_t f_mem;
  logic [31:0] f_ex_rs1, f_ex_rs2;
  logic f_retire_valid, f_flush, f_kill_ex, f_kill_mem;
  cpu01_retire_t f_retire;
  logic f_terminal_seen;
  logic [3:0] f_owned;
  logic [2:0] f_live;
  logic [2:0] f_iwait, f_irwait, f_dwait, f_drwait;
  logic [6:0] f_progress_age;
  logic [3:0] f_dage;
  logic f_mem_match1, f_mem_match2, f_wb_match1, f_wb_match2;
  logic f_forward_bad;
  logic [4:0] f_rank,f_previous_rank;
  logic f_previous_waiting;
  assign f_mem_match1=ex_q.valid&&ex_uses_rs1&&ex_q.dec.rs1!=0&&mem_q.valid&&mem_q.trace.rd_we&&mem_q.trace.rd_addr==ex_q.dec.rs1;
  assign f_mem_match2=ex_q.valid&&ex_uses_rs2&&ex_q.dec.rs2!=0&&mem_q.valid&&mem_q.trace.rd_we&&mem_q.trace.rd_addr==ex_q.dec.rs2;
  assign f_wb_match1=ex_q.valid&&ex_uses_rs1&&ex_q.dec.rs1!=0&&wb_forwardable&&wb_q.trace.rd_addr==ex_q.dec.rs1;
  assign f_wb_match2=ex_q.valid&&ex_uses_rs2&&ex_q.dec.rs2!=0&&wb_forwardable&&wb_q.trace.rd_addr==ex_q.dec.rs2;
  always_comb begin
    f_forward_bad=0;
    if(f_mem_match1) begin
      if(mem_forwardable) f_forward_bad|=ex_rs1!=mem_q.trace.rd_wdata||forward_rs1!=2||rs1_blocked;
      else f_forward_bad|=!rs1_blocked||forward_rs1!=0;
    end else if(f_wb_match1) f_forward_bad|=ex_rs1!=wb_q.trace.rd_wdata||forward_rs1!=1||rs1_blocked;
    if(f_mem_match2) begin
      if(mem_forwardable) f_forward_bad|=ex_rs2!=mem_q.trace.rd_wdata||forward_rs2!=2||rs2_blocked;
      else f_forward_bad|=!rs2_blocked||forward_rs2!=0;
    end else if(f_wb_match2) f_forward_bad|=ex_rs2!=wb_q.trace.rd_wdata||forward_rs2!=1||rs2_blocked;
    f_live={2'b0,fetch_pending_q}+{2'b0,if_q.valid}+{2'b0,id_q.valid}+{2'b0,ex_q.valid}+{2'b0,mem_q.valid}+{2'b0,wb_q.valid};
    // Rank the oldest live instruction. Four request/response opportunities
    // give ten MEM cycles at worst; downstream stage movement lowers the rank.
    // A retirement or discarded response ends the current progress interval.
    f_rank=0;
    if(wb_q.valid) f_rank=1;
    else if(mem_q.valid)begin
      if(!(mem_q.is_load||mem_q.is_store)||mem_q.done)f_rank=2;
      else if(mem_q.sent)f_rank=6-{2'b0,f_drwait};
      else f_rank=10-{2'b0,f_dwait};
    end else if(ex_q.valid)f_rank=11;
    else if(id_q.valid)f_rank=12;
    else if(if_q.valid)f_rank=13;
    else if(fetch_pending_q)f_rank=17-{2'b0,f_irwait};
  end
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if(!rst_ni) begin
      f_past<=0;f_iheld<=0;f_dheld<=0;f_ifhold<=0;f_idhold<=0;f_exhold<=0;f_memhold<=0;
      f_iaddr<=0;f_dpayload<=0;f_if<='0;f_id<='0;f_ex<='0;f_mem<='0;f_ex_rs1<=0;f_ex_rs2<=0;
      f_retire_valid<=0;f_retire<='0;f_terminal_seen<=0;f_flush<=0;f_kill_ex<=0;f_kill_mem<=0;
      f_owned<=0;f_iwait<=0;f_irwait<=0;f_dwait<=0;f_drwait<=0;f_progress_age<=0;f_dage<=0;
      f_previous_rank<=0;f_previous_waiting<=0;
    end else begin
      f_past<=1;
      f_iheld<=imem_req_valid_o&&!imem_req_ready_i;f_iaddr<=imem_req_addr_o;
      f_dheld<=dmem_req_valid_o&&!dmem_req_ready_i;
      f_dpayload<={dmem_req_addr_o,dmem_req_write_o,dmem_req_wdata_o,dmem_req_wstrb_o};
      f_ifhold<=if_q.valid&&!if_fire&&!flush_front;
      f_idhold<=id_q.valid&&!id_fire&&!flush_front;
      f_exhold<=ex_q.valid&&!ex_fire&&!id_fire&&!mem_fault_now&&!wb_fault_now;
      f_memhold<=mem_q.valid&&!mem_fire&&!d_rsp_fire&&!wb_fault_now;
      f_if<=if_q;f_id<=id_q;f_ex<=ex_q;f_mem<=mem_q;
      f_ex_rs1<=ex_rs1;f_ex_rs2<=ex_rs2;
      f_retire_valid<=wb_fire;f_retire<=wb_retirement;
      f_flush<=flush_front;f_kill_ex<=mem_fault_now||wb_fault_now;f_kill_mem<=wb_fault_now;
      if(retire_o.valid&&retire_o.trap) f_terminal_seen<=1;
      // Independent conservation: each accepted fetch is either live, retired,
      // returned-and-discarded, or killed in a named pipeline slot. No request
      // or state bit is silently credited as a second instruction.
      f_owned<=f_owned+4'(i_req_fire)-4'(wb_fire)-4'(discard_fetch)
        -4'(flush_front&&if_q.valid)-4'(flush_front&&id_q.valid)
        -4'((mem_fault_now||wb_fault_now)&&ex_q.valid)-4'(wb_fault_now&&mem_q.valid);
      f_iwait<=imem_req_valid_o&&!imem_req_ready_i ? f_iwait+1'b1:0;
      f_irwait<=imem_rsp_ready_o&&!imem_rsp_valid_i ? f_irwait+1'b1:0;
      f_dwait<=dmem_req_valid_o&&!dmem_req_ready_i ? f_dwait+1'b1:0;
      f_drwait<=dmem_rsp_ready_o&&!dmem_rsp_valid_i ? f_drwait+1'b1:0;
      f_progress_age<=f_live==0||wb_fire||discard_fetch ? 0:f_progress_age+1'b1;
      f_dage<=!mem_q.valid||!(mem_q.is_load||mem_q.is_store)||mem_q.done ? 0:f_dage+1'b1;
      f_previous_rank<=f_rank;f_previous_waiting<=f_live!=0&&!wb_fire&&!discard_fetch;
    end
  end
  always_comb begin
    proof_bad=0;
    proof_bad[0]=rst_ni&&f_forward_bad;
    proof_bad[1]=rst_ni&&f_past&&((f_ifhold&&if_q!=f_if)||(f_idhold&&id_q!=f_id)||
      (f_exhold&&(!ex_q.valid||{ex_q.pc,ex_q.insn,ex_q.seq,ex_q.dec,ex_q.trap,ex_q.cause,ex_q.tval}!=
       {f_ex.pc,f_ex.insn,f_ex.seq,f_ex.dec,f_ex.trap,f_ex.cause,f_ex.tval}||ex_q.rs1_value!=f_ex_rs1||ex_q.rs2_value!=f_ex_rs2))||
      (f_memhold&&(!mem_q.valid||mem_q.trace!=f_mem.trace||mem_q.seq!=f_mem.seq)));
    proof_bad[2]=rst_ni&&((f_iheld&&(!imem_req_valid_o||imem_req_addr_o!=f_iaddr))||
      (f_dheld&&(!dmem_req_valid_o||{dmem_req_addr_o,dmem_req_write_o,dmem_req_wdata_o,dmem_req_wstrb_o}!=f_dpayload)));
    proof_bad[3]=rst_ni&&((f_flush&&(if_q.valid||id_q.valid))||(f_kill_ex&&ex_q.valid)||(f_kill_mem&&mem_q.valid)||
      (terminal_retired_q&&!stop_q)||(halted_q&&!terminal_retired_q)||(wb_fault_now&&!stop_q)||
      (terminal_retired_q&&(wb_fire||dmem_req_valid_o))||
      (terminal_retired_q&&(if_q.valid||id_q.valid||ex_q.valid||mem_q.valid||wb_q.valid))||
      (stop_q&&(if_q.valid||id_q.valid||ex_q.valid||(mem_q.valid&&!mem_q.trace.trap)))||
      ((mem_fault_now||wb_fault_now)&&(ex_fire||id_fire||if_fire))||
      (wb_fault_now&&(dmem_req_valid_o||mem_fire)));
    proof_bad[4]=rst_ni&&(retire_o.valid!=f_retire_valid||(f_retire_valid&&retire_o!=f_retire)||
      (retire_o.valid&&retire_o.trap&&!terminal_retired_q)||(f_terminal_seen&&!terminal_retired_q)||
      (terminal_retired_q&&retire_o.valid&&!retire_o.trap)||
      (f_terminal_seen&&retire_o.valid)||f_owned!={1'b0,f_live});
    proof_bad[5]=rst_ni&&(gpr_q[0]!=0||(d_req_fire&&mem_q.sent)||(d_rsp_fire&&(!mem_q.sent||mem_q.done))||
      (i_rsp_fire&&!fetch_pending_q)||(i_req_fire&&fetch_pending_q&&!i_rsp_fire)||
      (fetch_req_held_q&&fetch_pending_q)||
      (mem_q.valid&&(mem_q.is_load||mem_q.is_store)&&mem_q.done&&!mem_q.sent));
    proof_bad[6]=rst_ni&&(f_iwait>3||f_irwait>3||f_dwait>3||f_drwait>3||
      (f_live!=0&&(f_rank==0||f_rank>17))||
      (f_previous_waiting&&!(f_rank<f_previous_rank)));
    proof_witness=0;
    proof_witness[0]=rst_ni&&f_past&&!halted_o;
    proof_witness[1]=rst_ni&&f_iheld&&imem_req_valid_o;
    proof_witness[2]=rst_ni&&f_dheld&&dmem_req_valid_o;
    proof_witness[3]=rst_ni&&f_mem_match1&&f_wb_match1&&mem_forwardable&&mem_q.trace.rd_wdata!=wb_q.trace.rd_wdata;
    proof_witness[4]=rst_ni&&f_mem_match1&&!mem_forwardable&&f_wb_match1;
    proof_witness[5]=rst_ni&&f_wb_match2&&!f_mem_match2;
    proof_witness[6]=rst_ni&&flush_front&&if_q.valid&&!if_fire;
    proof_witness[7]=rst_ni&&mem_fault_now&&ex_q.valid;
    proof_witness[8]=rst_ni&&redirect_now;
    proof_witness[9]=rst_ni&&retire_o.valid&&retire_o.trap;
    proof_witness[10]=rst_ni&&f_ifhold&&f_idhold&&f_exhold;
    proof_witness[11]=rst_ni&&f_dwait==3&&dmem_req_valid_o;
    proof_witness[12]=rst_ni&&f_drwait==3&&dmem_rsp_ready_o;
    proof_witness[13]=rst_ni&&retire_o.valid&&!retire_o.trap;
  end
`ifdef BOUNDED_FAIRNESS
  always_comb if(rst_ni) begin
    assume(f_iwait<3||imem_req_ready_i);
    assume(f_irwait<3||imem_rsp_valid_i);
    assume(f_dwait<3||dmem_req_ready_i);
    assume(f_drwait<3||dmem_rsp_valid_i);
  end
`endif
