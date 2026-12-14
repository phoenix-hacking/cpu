`timescale 1ns/1ps
// M/U architectural state. A CSR query is sampled at the same WB edge as its
// commit, after older work and cache maintenance; there is no speculative RMW.
module cpu04_csr (
  input logic clk_i,
  input logic rst_ni,
  input logic csr_valid_i,
  input logic [11:0] csr_addr_i,
  input logic [1:0] csr_op_i,
  input logic [31:0] csr_source_i,
  input logic csr_read_i,
  input logic csr_write_i,
  input logic csr_commit_i,
  output logic [31:0] csr_rdata_o,
  output logic csr_illegal_o,
  input logic retire_success_i,
  input logic trap_valid_i,
  input logic [31:0] trap_pc_i,
  input logic [31:0] trap_cause_i,
  input logic [31:0] trap_tval_i,
  input logic mret_commit_i,
  input logic irq_software_i,
  input logic irq_timer_i,
  input logic irq_external_i,
  input logic [63:0] time_i,
  output logic irq_pending_o,
  output logic irq_wake_o,
  output logic [31:0] irq_cause_o,
  output logic [31:0] trap_vector_o,
  output logic [31:0] mret_pc_o,
  output logic mret_illegal_o,
  output logic wfi_illegal_o,
  output logic [1:0] privilege_o,
  output logic [1:0] data_privilege_o,
  output cpu04_pkg::csr_state_t state_o,
  output logic [31:0] proof_bad,
  output logic [31:0] proof_witness
);
  import cpu04_pkg::*;
  csr_state_t state_q;
  logic [31:0] read_value, write_value, pending, enabled;
  logic implemented, counter_blocked, write_commit;
  logic [4:0] counter_index;
  logic unused_trap_alignment;
  assign unused_trap_alignment = trap_pc_i[0];

  assign pending = {20'b0,irq_external_i,3'b0,irq_timer_i,3'b0,irq_software_i,3'b0};
  assign enabled = pending & state_q.mie;
  assign privilege_o = state_q.privilege;
  assign data_privilege_o = state_q.mstatus[17] ? state_q.mstatus[12:11] :
                           state_q.privilege;
  assign mret_pc_o = state_q.mepc;
  assign mret_illegal_o = state_q.privilege != PRIV_M;
  // CPU4 chooses U-mode WFI support when TW=0; TW=1 traps immediately.
  assign wfi_illegal_o = state_q.privilege != PRIV_M && state_q.mstatus[21];
  assign irq_wake_o = |enabled;
  assign irq_pending_o = irq_wake_o &&
                         (state_q.privilege != PRIV_M || state_q.mstatus[3]);
  assign irq_cause_o = enabled[11] ? 32'h8000000b :
                       enabled[3] ? 32'h80000003 : 32'h80000007;
  assign trap_vector_o = {state_q.mtvec[31:2],2'b00} +
    ((trap_cause_i[31] && state_q.mtvec[1:0] == 2'b01) ?
       {1'b0,trap_cause_i[28:0],2'b00} : 32'b0);

  always_comb begin
    state_o = state_q;
    state_o.mip = pending;
    implemented = 1'b1;
    counter_blocked = 1'b0;
    counter_index = 0;
    read_value = '0;
    case (csr_addr_i)
      12'h300: read_value = state_q.mstatus;
      12'h301: read_value = MISA_VALUE;
      12'h304: read_value = state_q.mie;
      12'h305: read_value = state_q.mtvec;
      12'h306: read_value = state_q.mcounteren;
      12'h310: read_value = 0; // mstatush: fixed little endian, no S/H/MDT.
      12'h320: read_value = state_q.mcountinhibit;
      12'h340: read_value = state_q.mscratch;
      12'h341: read_value = state_q.mepc;
      12'h342: read_value = state_q.mcause;
      12'h343: read_value = state_q.mtval;
      12'h344: read_value = pending;
      12'hB00,12'hC00: read_value = state_q.mcycle[31:0];
      12'hB80,12'hC80: read_value = state_q.mcycle[63:32];
      12'hB02,12'hC02: read_value = state_q.minstret[31:0];
      12'hB82,12'hC82: read_value = state_q.minstret[63:32];
      12'hC01: read_value = time_i[31:0];
      12'hC81: read_value = time_i[63:32];
      12'hF11,12'hF12,12'hF14,12'hF15: read_value = 0;
      12'hF13: read_value = 1;
      default: begin
        if (csr_addr_i >= 12'h3A0 && csr_addr_i <= 12'h3A3)
          read_value = state_q.pmpcfg[csr_addr_i[1:0]*4 +: 4];
        else if (csr_addr_i >= 12'h3B0 && csr_addr_i <= 12'h3BF)
          read_value = state_q.pmpaddr[csr_addr_i[3:0]];
        else implemented = 1'b0;
      end
    endcase
    if (csr_addr_i == 12'hC00 || csr_addr_i == 12'hC80) counter_index = 0;
    else if (csr_addr_i == 12'hC01 || csr_addr_i == 12'hC81) counter_index = 1;
    else counter_index = 2;
    if (csr_addr_i[11:8] == 4'hC && state_q.privilege == PRIV_U)
      counter_blocked = !state_q.mcounteren[counter_index];
    csr_illegal_o = csr_valid_i && (!implemented || counter_blocked ||
      state_q.privilege < csr_addr_i[9:8] ||
      (csr_write_i && csr_addr_i[11:10] == 2'b11));
    // None of the implemented standard CSRs has a read side effect. Still
    // expose the architecturally suppressed read as zero for auditing.
    csr_rdata_o = csr_read_i ? read_value : 32'b0;
    case (csr_op_i)
      2'b01: write_value = csr_source_i;
      2'b10: write_value = read_value | csr_source_i;
      2'b11: write_value = read_value & ~csr_source_i;
      default: write_value = read_value;
    endcase
    write_commit = csr_valid_i && csr_write_i && csr_commit_i && !csr_illegal_o;
  end

  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      state_q <= '0;
      state_q.privilege <= PRIV_M;
    end else begin
      if (!state_q.mcountinhibit[0]) state_q.mcycle <= state_q.mcycle + 64'd1;
      if (retire_success_i && !state_q.mcountinhibit[2])
        state_q.minstret <= state_q.minstret + 64'd1;
      if (trap_valid_i) begin
        state_q.mepc <= {trap_pc_i[31:1],1'b0};
        state_q.mcause <= trap_cause_i;
        state_q.mtval <= trap_tval_i;
        state_q.mstatus[12:11] <= state_q.privilege;
        state_q.mstatus[7] <= state_q.mstatus[3];
        state_q.mstatus[3] <= 1'b0;
        state_q.privilege <= PRIV_M;
      end else if (mret_commit_i && !mret_illegal_o) begin
        state_q.privilege <= state_q.mstatus[12:11];
        state_q.mstatus[3] <= state_q.mstatus[7];
        state_q.mstatus[7] <= 1'b1;
        state_q.mstatus[12:11] <= PRIV_U;
        if (state_q.mstatus[12:11] != PRIV_M) state_q.mstatus[17] <= 1'b0;
      end else if (write_commit) begin
        case (csr_addr_i)
          12'h300: begin
            state_q.mstatus <= write_value & MSTATUS_MASK;
            state_q.mstatus[12:11] <= write_value[12:11] == PRIV_M ? PRIV_M : PRIV_U;
          end
          12'h304: state_q.mie <= write_value & IRQ_MASK;
          12'h305: state_q.mtvec <= {write_value[31:2],1'b0,write_value[1:0] == 2'b01};
          12'h306: state_q.mcounteren <= write_value & 32'h7;
          12'h320: state_q.mcountinhibit <= write_value & 32'h5;
          12'h340: state_q.mscratch <= write_value;
          12'h341: state_q.mepc <= {write_value[31:1],1'b0};
          12'h342: state_q.mcause <= write_value;
          12'h343: state_q.mtval <= write_value;
          // The explicit write suppresses the implicit counter increment.
          12'hB00: state_q.mcycle <= {state_q.mcycle[63:32],write_value};
          12'hB80: state_q.mcycle <= {write_value,state_q.mcycle[31:0]};
          12'hB02: state_q.minstret <= {state_q.minstret[63:32],write_value};
          12'hB82: state_q.minstret <= {write_value,state_q.minstret[31:0]};
          default: begin
            for (int entry=0; entry<PMP_ENTRIES; entry++) begin
              if (csr_addr_i == 12'h3A0 + 12'(entry/4) && !state_q.pmpcfg[entry][7]) begin
                state_q.pmpcfg[entry] <= write_value[(entry%4)*8 +: 8] & 8'h9f;
                if (!write_value[(entry%4)*8]) state_q.pmpcfg[entry][1] <= 1'b0;
              end
              if (csr_addr_i == 12'h3B0 + 12'(entry) && !state_q.pmpcfg[entry][7]) begin
                if (entry == PMP_ENTRIES-1)
                  state_q.pmpaddr[entry] <= write_value & 32'h3fffffff;
                else if (!(state_q.pmpcfg[entry+1][7] && state_q.pmpcfg[entry+1][4:3] == 2'b01))
                  state_q.pmpaddr[entry] <= write_value & 32'h3fffffff;
              end
            end
          end
        endcase
      end
    end
  end

`ifndef SYNTHESIS
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    !(trap_valid_i && (csr_commit_i || mret_commit_i)));
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    csr_commit_i |-> csr_valid_i && !csr_illegal_o);
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    mret_commit_i |-> !mret_illegal_o);
  for (genvar p=0; p<PMP_ENTRIES; p++) begin : g_lock_assert
    assert property (@(posedge clk_i) disable iff (!rst_ni)
      state_q.pmpcfg[p][7] |=> $stable(state_q.pmpcfg[p]) && $stable(state_q.pmpaddr[p]));
  end
`endif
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

endmodule
