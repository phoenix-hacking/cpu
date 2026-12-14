`timescale 1ns/1ps
// M/S/U privilege with RV64 WARL state. All CSR/return/trap changes commit at
// the oldest instruction boundary. Unsupported counters/CSRs trap explicitly.
module cpu05_csr #(
  parameter logic [63:0] HART_ID=0
)(
  input logic clk_i,rst_ni,
  input logic [11:0] irq_i,
  input logic [63:0] time_i,
  input logic [11:0] addr_i,
  input logic read_i,write_i,commit_i,
  input logic [63:0] wdata_i,
  // Precomputed writes remain the default for direct CSR clients. An
  // instruction client supplies its operation and source so SEIP can use
  // its software latch, excluding the external pending input, for RMW.
  input logic [1:0] write_op_i=2'b01,
  input logic write_source_seip_i=1'b0,
  output logic [63:0] rdata_o,
  output logic illegal_o,
  input logic [1:0] retire_count_i,
  input logic fp_dirty_i,
  input logic [4:0] fp_flags_i,
  input logic trap_i,trap_interrupt_i,
  input logic [63:0] trap_pc_i,trap_cause_i,trap_value_i,
  input logic mret_i,sret_i,
  output logic [63:0] trap_target_o,return_target_o,
  output logic interrupt_pending_o,wake_o,
  output logic [63:0] interrupt_cause_o,
  output cpu05_pkg::csr_state_t state_o,
  output logic[31:0] proof_bad,proof_witness,
  output logic proof_target0,proof_target1,proof_target2,proof_target3,proof_target4,proof_target5
);
  import cpu05_pkg::*;
  localparam logic [63:0] MSTATUS_MASK=64'h00000000007e79aa;
  localparam logic [63:0] SSTATUS_MASK=64'h80000003000de122;
  localparam logic [63:0] IRQ_MASK=64'h0000000000000aaa;
  localparam logic [63:0] S_IRQ_MASK=64'h0000000000000222;
  csr_state_t q;
  logic exists,denied,delegated;
  logic [63:0] effective_mstatus,pending;
  logic [1:0] trap_mode;
  integer pmp_index;
  logic enabled;
  always_comb begin
    state_o=q;
    state_o.mip=(q.mip|{52'b0,irq_i})&IRQ_MASK;
    effective_mstatus=q.mstatus|64'h0000000a00000000;
    effective_mstatus[63]=(q.mstatus[14:13]==3);
    state_o.mstatus=effective_mstatus;
    exists=1; rdata_o=0; pmp_index=0;
    case(addr_i)
      12'h001:rdata_o={59'b0,q.fcsr[4:0]};
      12'h002:rdata_o={61'b0,q.fcsr[7:5]};
      12'h003:rdata_o={56'b0,q.fcsr};
      12'h100:rdata_o=effective_mstatus&SSTATUS_MASK;
      12'h104:rdata_o=q.mie&q.mideleg;
      12'h105:rdata_o=q.stvec;
      12'h106:rdata_o=q.scounteren;
      12'h140:rdata_o=q.sscratch;
      12'h141:rdata_o=q.sepc;
      12'h142:rdata_o=q.scause;
      12'h143:rdata_o=q.stval;
      12'h144:rdata_o=state_o.mip&q.mideleg;
      12'h180:rdata_o=q.satp;
      12'h300:rdata_o=effective_mstatus;
      12'h301:rdata_o=MISA_VALUE;
      12'h302:rdata_o=q.medeleg;
      12'h303:rdata_o=q.mideleg;
      12'h304:rdata_o=q.mie;
      12'h305:rdata_o=q.mtvec;
      12'h306:rdata_o=q.mcounteren;
      12'h320:rdata_o=q.mcountinhibit;
      12'h340:rdata_o=q.mscratch;
      12'h341:rdata_o=q.mepc;
      12'h342:rdata_o=q.mcause;
      12'h343:rdata_o=q.mtval;
      12'h344:rdata_o=state_o.mip;
      12'h3a0:for(int k=0;k<8;k++)rdata_o[k*8+:8]=q.pmpcfg[k];
      12'h3a2:for(int k=0;k<8;k++)rdata_o[k*8+:8]=q.pmpcfg[k+8];
      12'hb00,12'hc00:rdata_o=q.mcycle;
      12'hc01:rdata_o=time_i;
      12'hb02,12'hc02:rdata_o=q.minstret;
      12'hf11,12'hf12,12'hf13:rdata_o=0;
      12'hf14:rdata_o=HART_ID;
      default:begin
        if(addr_i>=12'h3b0 && addr_i<=12'h3bf)begin
          pmp_index=int'(addr_i[3:0]); rdata_o={10'b0,q.pmpaddr[pmp_index]};
        end else exists=0;
      end
    endcase
    denied=(q.privilege<addr_i[9:8]) || (write_i && addr_i[11:10]==2'b11);
    if(addr_i<=12'h003 && addr_i>=12'h001 && q.mstatus[14:13]==0)denied=1;
    if(addr_i==12'h180 && q.privilege==PRIV_S && q.mstatus[20])denied=1;
    if(addr_i>=12'hc00 && addr_i<=12'hc02 && q.privilege!=PRIV_M)begin
      if(!q.mcounteren[{4'b0,addr_i[1:0]}])denied=1;
      if(q.privilege==PRIV_U && !q.scounteren[{4'b0,addr_i[1:0]}])denied=1;
    end
    illegal_o=(read_i||write_i)&&(!exists||denied);
    delegated=(q.privilege!=PRIV_M) && (trap_cause_i<64) &&
      (trap_interrupt_i?q.mideleg[trap_cause_i[5:0]]:q.medeleg[trap_cause_i[5:0]]);
    trap_mode=delegated?PRIV_S:PRIV_M;
    trap_target_o=(delegated?q.stvec:q.mtvec)&~64'd3;
    if(trap_interrupt_i && (delegated?q.stvec[1:0]:q.mtvec[1:0])==1)
      trap_target_o=trap_target_o+(trap_cause_i<<2);
    return_target_o=sret_i?q.sepc:q.mepc;
    pending=state_o.mip&q.mie;
    wake_o=(pending!=0);
    interrupt_pending_o=0; interrupt_cause_o=0; enabled=0;
    // Destination privilege outranks source priority. Process delegated
    // S-mode interrupts first so any eligible M-mode interrupt replaces them.
    // Reverse source traversal leaves MEI/MSI/MTI/SEI/SSI/STI priority last.
    for(int destination=0;destination<2;destination++)begin
      for(int p=0;p<6;p++)begin
        int bit_number;
        case(p)
          0:bit_number=5; 1:bit_number=1; 2:bit_number=9;
          3:bit_number=7; 4:bit_number=3; default:bit_number=11;
        endcase
        if(q.mideleg[bit_number])enabled=(q.privilege==PRIV_U)||(q.privilege==PRIV_S && q.mstatus[1]);
        else enabled=(q.privilege!=PRIV_M)||q.mstatus[3];
        if(pending[bit_number]&&enabled && q.mideleg[bit_number]==(destination==0))begin
          interrupt_pending_o=1; interrupt_cause_o=64'(bit_number);
        end
      end
    end
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      q<='0; q.privilege<=PRIV_M;
    end else begin
      if(!q.mcountinhibit[0])q.mcycle<=q.mcycle+1;
      if(!q.mcountinhibit[2])q.minstret<=q.minstret+{62'b0,retire_count_i};
      if(fp_dirty_i)begin q.mstatus[14:13]<=3; q.fcsr[4:0]<=q.fcsr[4:0]|fp_flags_i; end
      if(commit_i && !illegal_o && write_i)begin
        case(addr_i)
          12'h001:begin q.fcsr[4:0]<=wdata_i[4:0]; q.mstatus[14:13]<=3; end
          12'h002:begin q.fcsr[7:5]<=wdata_i[2:0]; q.mstatus[14:13]<=3; end
          12'h003:begin q.fcsr<=wdata_i[7:0]; q.mstatus[14:13]<=3; end
          12'h100:q.mstatus<=(q.mstatus&~SSTATUS_MASK)|(wdata_i&SSTATUS_MASK&MSTATUS_MASK);
          12'h104:q.mie<=(q.mie&~q.mideleg)|(wdata_i&q.mideleg&IRQ_MASK);
          12'h105:q.stvec<={wdata_i[63:2],1'b0,wdata_i[1:0]==1};
          12'h106:q.scounteren<=wdata_i&7;
          12'h140:q.sscratch<=wdata_i;
          12'h141:q.sepc<=wdata_i&~64'd1;
          12'h142:q.scause<=wdata_i;
          12'h143:q.stval<=wdata_i;
          // Undelegated SIP bits are read-only zero, not aliases that clear
          // the corresponding machine pending bit on an otherwise legal write.
          12'h144:if(q.mideleg[1])q.mip[1]<=wdata_i[1];
          12'h180:if(wdata_i[63:60]==0 || wdata_i[63:60]==8)q.satp<=wdata_i;
          12'h300:begin
            q.mstatus<=wdata_i&MSTATUS_MASK;
            if(wdata_i[12:11]==2)q.mstatus[12:11]<=PRIV_U;
          end
          12'h302:q.medeleg<=wdata_i&64'hb3ff;
          12'h303:q.mideleg<=wdata_i&S_IRQ_MASK;
          12'h304:q.mie<=wdata_i&IRQ_MASK;
          12'h305:q.mtvec<={wdata_i[63:2],1'b0,wdata_i[1:0]==1};
          12'h306:q.mcounteren<=wdata_i&7;
          12'h320:q.mcountinhibit<=wdata_i&5;
          12'h340:q.mscratch<=wdata_i;
          12'h341:q.mepc<=wdata_i&~64'd1;
          12'h342:q.mcause<=wdata_i;
          12'h343:q.mtval<=wdata_i;
          12'h344:begin
            logic [63:0] next_pending;
            next_pending = wdata_i & S_IRQ_MASK;
            case (write_op_i)
              2'b10: next_pending[9] = q.mip[9] | write_source_seip_i;
              2'b11: next_pending[9] = q.mip[9] & ~write_source_seip_i;
              default: ; // CSRRW and precomputed writes replace the bit.
            endcase
            q.mip <= next_pending;
          end
          12'h3a0,12'h3a2:begin
            for(int k=0;k<8;k++)begin
              int entry;
              entry=k+(addr_i==12'h3a2 ?8:0);
              if(!q.pmpcfg[entry][7])begin
                q.pmpcfg[entry]<=wdata_i[k*8+:8]&8'h9f;
                if(wdata_i[k*8+1]&&!wdata_i[k*8])q.pmpcfg[entry][1]<=0;
              end
            end
          end
          12'hb00:q.mcycle<=wdata_i;
          12'hb02:q.minstret<=wdata_i;
          default:begin
            if(addr_i>=12'h3b0 && addr_i<=12'h3bf)begin
              int entry;
              entry=int'(addr_i[3:0]);
              if(!q.pmpcfg[entry][7] && (entry==15 || !(q.pmpcfg[entry+1][7] && q.pmpcfg[entry+1][4:3]==1)))
                q.pmpaddr[entry]<=wdata_i[53:0];
            end
          end
        endcase
      end
      if(trap_i)begin
        q.privilege<=trap_mode;
        if(delegated)begin
          q.sepc<=trap_pc_i&~64'd1; q.scause<={trap_interrupt_i,trap_cause_i[62:0]}; q.stval<=trap_value_i;
          q.mstatus[5]<=q.mstatus[1]; q.mstatus[1]<=0; q.mstatus[8]<=(q.privilege==PRIV_S);
        end else begin
          q.mepc<=trap_pc_i&~64'd1; q.mcause<={trap_interrupt_i,trap_cause_i[62:0]}; q.mtval<=trap_value_i;
          q.mstatus[7]<=q.mstatus[3]; q.mstatus[3]<=0; q.mstatus[12:11]<=q.privilege;
        end
      end else if(mret_i)begin
        q.privilege<=q.mstatus[12:11]; q.mstatus[3]<=q.mstatus[7]; q.mstatus[7]<=1;
        q.mstatus[12:11]<=PRIV_U;
        if(q.mstatus[12:11]!=PRIV_M)q.mstatus[17]<=0;
      end else if(sret_i)begin
        q.privilege<=q.mstatus[8]?PRIV_S:PRIV_U;
        q.mstatus[1]<=q.mstatus[5]; q.mstatus[5]<=1; q.mstatus[8]<=0; q.mstatus[17]<=0;
      end
    end
  end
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

assign proof_target0=proof_bad[0];
assign proof_target1=proof_bad[1];
assign proof_target2=proof_bad[2];
assign proof_target3=proof_bad[3];
assign proof_target4=proof_bad[4];
assign proof_target5=proof_bad[5];

logic formal_reset_seen=0;
  always_ff @(posedge clk_i) begin
    formal_reset_seen<=1;
    if(!formal_reset_seen) assume(!rst_ni);
  end
  always_comb if(formal_reset_seen) assert(proof_bad[3:0]==0);
always_comb cover(formal_reset_seen&&proof_witness[0]);
always_comb cover(formal_reset_seen&&proof_witness[1]);
always_comb cover(formal_reset_seen&&proof_witness[2]);
always_comb cover(formal_reset_seen&&proof_witness[3]);
always_comb cover(formal_reset_seen&&proof_witness[4]);
always_comb cover(formal_reset_seen&&proof_witness[5]);
always_comb cover(formal_reset_seen&&proof_witness[6]);
always_comb cover(formal_reset_seen&&proof_witness[7]);
always_comb cover(formal_reset_seen&&proof_witness[8]);
always_comb cover(formal_reset_seen&&proof_witness[9]);

endmodule
