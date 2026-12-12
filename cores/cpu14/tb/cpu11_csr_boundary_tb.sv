`timescale 1ns/1ps
// Independent finite interface matrix for pending aliases and IRQ arbitration.
// Expected outcomes use architectural bit rules and target-privilege groups;
// neither the DUT's masks nor its arbitration implementation are imported.
module cpu11_csr_boundary_tb;
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  logic clk;
  initial begin clk=0;forever #5 clk=~clk;end
  logic rst_n=0;
  logic [11:0] irq=0,addr=0;
  logic rd=0,wr=0,commit=0,illegal;
  logic [63:0] wdata=0,rdata;
  logic [1:0] write_op=1;
  logic source_seip=0;
  logic mret=0,interrupt_pending,wake;
  logic [63:0] cause,trap_target,return_target;
  csr_state_t actual;
  rv64_model reference_model;
  int alias_cases=0,seip_cases=0,reference_instruction_cases=0,priority_cases=0,checks=0;

  cpu11_csr dut(.clk_i(clk),.rst_ni(rst_n),.irq_i(irq),.time_i(64'b0),
    .addr_i(addr),.read_i(rd),.write_i(wr),.commit_i(commit),.wdata_i(wdata),
    .write_op_i(write_op),.write_source_seip_i(source_seip),
    .rdata_o(rdata),.illegal_o(illegal),.retire_count_i(3'b0),
    .fp_dirty_i(1'b0),.fp_flags_i(5'b0),.trap_i(1'b0),.trap_interrupt_i(1'b0),
    .trap_pc_i(64'b0),.trap_cause_i(64'b0),.trap_value_i(64'b0),
    .mret_i(mret),.sret_i(1'b0),.trap_target_o(trap_target),
    .return_target_o(return_target),.interrupt_pending_o(interrupt_pending),
    .wake_o(wake),.interrupt_cause_o(cause),.state_o(actual));

  task automatic verify(input bit condition,input string id,input string detail);
    checks++;
    if(!condition)$fatal(1,"%s %s",id,detail);
  endtask
  task automatic reset_state;
    @(negedge clk);rst_n=0;irq=0;rd=0;wr=0;commit=0;mret=0;write_op=1;source_seip=0;
    reference_model.reset();
    repeat(2)@(negedge clk);
    rst_n=1;
  endtask
  task automatic store_csr(input logic [11:0] number,input logic [63:0] value,
      input bit permitted=1);
    @(negedge clk);addr=number;rd=1;wr=1;commit=1;wdata=value;write_op=1;source_seip=value[9];
    #1;verify(illegal==!permitted,"CPU11_CSR_MATRIX_ACCESS",$sformatf("CSR %h access",number));
    @(negedge clk);commit=0;rd=0;wr=0;
    if(permitted)reference_model.csr_write(number,value);
  endtask
  task automatic enter_mode(input logic [1:0] mode,input logic [1:0] enables=0);
    logic [63:0] status;
    status=64'(mode)<<11;
    status[7]=enables[1];status[1]=enables[0];
    store_csr(12'h300,status);
    @(negedge clk);mret=1;
    @(negedge clk);mret=0;
    reference_model.state.privilege=mode;
    reference_model.state.mstatus[3]=enables[1];
    reference_model.state.mstatus[1]=enables[0];
    verify(actual.privilege==mode,"CPU11_CSR_MATRIX_MODE","MRET context setup");
  endtask
  function automatic logic [11:0] six_sources(input int bits);
    logic [11:0] result;
    result=0;
    result[1]=bits[0];result[3]=bits[1];result[5]=bits[2];
    result[7]=bits[3];result[9]=bits[4];result[11]=bits[5];
    return result;
  endfunction
  function automatic logic [63:0] delegation(input int bits);
    logic [63:0] result;
    result=0;result[1]=bits[0];result[5]=bits[1];result[9]=bits[2];
    return result;
  endfunction
  function automatic int source_at(input int rank);
    case(rank)
      0:return 11;1:return 3;2:return 7;3:return 9;4:return 1;default:return 5;
    endcase
  endfunction
  // The oracle first partitions eligible requests by trap destination. It
  // then scans the documented source order in the chosen destination group.
  function automatic int expected_irq(input logic [11:0] pending,enabled,
      input logic [63:0] delegated_bits,input logic [1:0] mode,globals);
    logic [11:0] machine_set,supervisor_set,selected;
    machine_set=pending&enabled&~delegated_bits[11:0];
    supervisor_set=pending&enabled&delegated_bits[11:0];
    if(mode==PRIV_M&&!globals[1])machine_set=0;
    if(mode==PRIV_M||(mode==PRIV_S&&!globals[0]))supervisor_set=0;
    selected=machine_set!=0?machine_set:supervisor_set;
    for(int rank=0;rank<6;rank++)if(selected[source_at(rank)])return source_at(rank);
    return -1;
  endfunction

  initial begin
    reference_model=new();
    // SIP: every implemented origin mode, delegated/not, prior software bit,
    // write class and external SSIP level. Other pending bits must survive.
    for(int mode_index=0;mode_index<3;mode_index++)begin
      logic [1:0] mode;
      mode=mode_index==2?PRIV_M:2'(mode_index);
      for(int delegated=0;delegated<2;delegated++)
      for(int previous=0;previous<2;previous++)
      for(int write_kind=0;write_kind<4;write_kind++)
      for(int external_level=0;external_level<2;external_level++)begin
        logic [63:0] desired,expected;
        bit model_legal;
        desired=write_kind==0?0:write_kind==1?2:write_kind==2?'1:64'h220;
        reset_state();
        store_csr(12'h344,64'h220|(64'(previous)<<1));
        store_csr(12'h303,64'(delegated)<<1);
        enter_mode(mode);
        irq[1]=1'(external_level);reference_model.irqs=irq;
        store_csr(12'h144,desired,mode!=PRIV_U);
        expected=64'h220;
        expected[1]=(delegated!=0&&mode!=PRIV_U)?desired[1]:1'(previous);
        verify(actual.mip==(expected|{52'b0,irq}),"CPU11_SIP_DELEGATION",
          $sformatf("mode=%0d delegated=%0d previous=%0d write=%h external=%0d got=%h expected=%h",
            mode,delegated,previous,desired,external_level,actual.mip,expected|{52'b0,irq}));
        verify(reference_model.state.mip==expected,"CPU11_SIP_REFERENCE","independent reference preserved software pending state");
        irq=0;reference_model.irqs=0;#1;
        verify(actual.mip==expected,"CPU11_SIP_DELEGATION","deasserted external line exposes retained latch");
        if(mode!=PRIV_U)begin
          addr=12'h144;rd=1;#1;
          verify(rdata==(expected&(64'(delegated)<<1)),"CPU11_SIP_READ","delegated read view");
          verify(reference_model.csr_read(12'h144,0,model_legal)==rdata&&model_legal,
            "CPU11_SIP_REFERENCE","reference alias read");
          rd=0;
        end
        alias_cases++;
      end
    end
    // MIP.SEIP: compare the returned OR'ed view and the independent software
    // latch after external deassertion for write/set/clear and other-bit masks.
    for(int previous=0;previous<2;previous++)
    for(int external_level=0;external_level<2;external_level++)
    for(int op=1;op<=3;op++)
    for(int source_bit=0;source_bit<2;source_bit++)
    for(int other_bits=0;other_bits<4;other_bits++)begin
      logic [63:0] source,old_view,combined,expected;
      logic [31:0] instruction;
      retire_t model_result;
      bit expected_seip;
      reset_state();store_csr(12'h344,64'h22|(64'(previous)<<9));
      irq[9]=1'(external_level);
      source=(64'(source_bit)<<9)|(64'(other_bits[0])<<1)|(64'(other_bits[1])<<5);
      // Exercise the model's actual instruction path, including rd == rs1.
      // The expected latch and returned view below are derived independently.
      reference_model.irqs=irq;reference_model.x[5]=source;
      instruction={12'h344,5'd5,3'(op),5'd5,7'h73};
      reference_model.memory.write(0,{32'b0,instruction},4);
      @(negedge clk);addr=12'h344;rd=1;wr=1;write_op=2'(op);source_seip=source[9];
      #1;old_view=64'h22|(64'((previous!=0)||(external_level!=0))<<9);
      verify(!illegal&&rdata==old_view,"CPU11_SEIP_READ","hardware line contributes to CSR read");
      case(op)
        1:begin combined=source;expected_seip=source[9];end
        2:begin combined=old_view|source;expected_seip=1'(previous)||source[9];end
        default:begin combined=old_view&~source;expected_seip=1'(previous)&&!source[9];end
      endcase
      wdata=combined;commit=1;
      @(negedge clk);commit=0;rd=0;wr=0;irq=0;#1;
      expected=combined&64'h222;expected[9]=expected_seip;
      verify(actual.mip==expected,"CPU11_SEIP_RMW",
        $sformatf("old=%0d external=%0d op=%0d source=%h got=%h expected=%h",
          previous,external_level,op,source,actual.mip,expected));
      model_result=reference_model.step('0);
      verify(!model_result.trap&&model_result.rd_write&&model_result.rd==5&&
        model_result.rd_data==old_view&&model_result.next_pc==4&&
        reference_model.x[5]==old_view,"CPU11_SEIP_REFERENCE_RETIRE",
        "CSRRW/RS/RC read result survives source/destination aliasing");
      verify(reference_model.state.mip==expected,"CPU11_SEIP_REFERENCE_STATE",
        $sformatf("old=%0d external=%0d op=%0d source=%h got=%h expected=%h",
          previous,external_level,op,source,reference_model.state.mip,expected));
      reference_instruction_cases++;
      seip_cases++;
    end
    // All 8 delegation masks x 3 modes x 4 global-enable combinations x
    // 64 individual-enable masks x 64 pending masks: 393,216 arbitration cells.
    for(int delegated=0;delegated<8;delegated++)
    for(int mode_index=0;mode_index<3;mode_index++)
    for(int global_bits=0;global_bits<4;global_bits++)
    for(int enabled=0;enabled<64;enabled++)begin
      logic [1:0] mode;
      mode=mode_index==2?PRIV_M:2'(mode_index);
      reset_state();store_csr(12'h303,delegation(delegated));
      store_csr(12'h304,{52'b0,six_sources(enabled)});
      enter_mode(mode,2'(global_bits));
      for(int pending_bits=0;pending_bits<64;pending_bits++)begin
        int expected;
        bit model_pending;
        bit [63:0] model_cause;
        irq=six_sources(pending_bits);reference_model.irqs=irq;#1;
        expected=expected_irq(irq,six_sources(enabled),delegation(delegated),mode,2'(global_bits));
        verify(interrupt_pending==(expected>=0)&&(expected<0||cause==64'(expected)),
          "CPU11_IRQ_DESTINATION_PRIORITY",
          $sformatf("mode=%0d globals=%0d delegation=%h enable=%h pending=%h got=%0d/%0d expected=%0d",
            mode,global_bits,delegation(delegated),six_sources(enabled),irq,interrupt_pending,cause,expected));
        verify(wake==((irq&six_sources(enabled))!=0),"CPU11_IRQ_WAKE","local wake ignores delegation/global enable");
        model_pending=reference_model.eligible_interrupt(model_cause);
        verify(model_pending==(expected>=0)&&(expected<0||model_cause==64'(expected)),
          "CPU11_IRQ_REFERENCE","reference independently matches target-first interrupt priority");
        priority_cases++;
      end
    end
    verify(alias_cases==96&&seip_cases==96&&reference_instruction_cases==96&&priority_cases==393216,
      "CPU11_CSR_MATRIX_VACUITY","all declared Cartesian products executed");
    $display("CPU11_CSR_BOUNDARY_PASS alias_cases=%0d seip_cases=%0d reference_instruction_cases=%0d priority_cases=%0d checks=%0d",
      alias_cases,seip_cases,reference_instruction_cases,priority_cases,checks);
    $finish;
  end
  initial begin #20000000;$fatal(1,"CPU11_CSR_MATRIX_TIMEOUT");end
  logic unused_outputs;
  assign unused_outputs=^{trap_target,return_target,actual};
endmodule
