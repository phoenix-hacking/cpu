`timescale 1ns/1ps
package cpu13_fusion_pkg;
  // A fused execution owner retains both original architectural instructions.
  // Dynamic rename/ROB ownership is assigned afresh on every allocation.
  typedef struct packed {
    logic valid;
    logic[63:0] first_token,second_token;
    cpu08_pkg::uop_t first_uop,second_uop;
  } fusion_request_t;

  typedef struct packed {
    logic[63:0] allocated_pairs,issued_pairs,dissolved_pairs;
    logic[63:0] completed_members,stale_members;
  } fusion_debug_t;

  function automatic logic lui_addi_pair(input cpu08_pkg::uop_t first_uop,
                                         input cpu08_pkg::uop_t second_uop);
    logic valid_lengths,plain_integer,metadata_matches;
    logic unused_metadata;
    unused_metadata=^{first_uop,second_uop};
    valid_lengths=(first_uop.length==2||first_uop.length==4)&&
                  (second_uop.length==2||second_uop.length==4);
    plain_integer=first_uop.kind==cpu08_pkg::OP_ALU&&second_uop.kind==cpu08_pkg::OP_ALU&&
      !first_uop.fault&&!second_uop.fault&&!first_uop.interrupt_taken&&!second_uop.interrupt_taken&&
      !first_uop.serializing&&!second_uop.serializing&&!first_uop.fp_dirty&&!second_uop.fp_dirty&&
      first_uop.destination_valid&&second_uop.destination_valid&&
      !first_uop.destination_fp&&!second_uop.destination_fp&&
      first_uop.source_used==0&&second_uop.source_used==3'b001&&
      first_uop.source_fp==0&&second_uop.source_fp==0;
    metadata_matches=first_uop.destination==first_uop.insn[11:7]&&
      second_uop.destination==second_uop.insn[11:7]&&
      second_uop.source_reg[0]==second_uop.insn[19:15];
    return valid_lengths&&plain_integer&&metadata_matches&&
      first_uop.insn[6:0]==7'h37&&second_uop.insn[6:0]==7'h13&&second_uop.insn[14:12]==3'b000&&
      first_uop.destination!=0&&first_uop.destination==second_uop.destination&&
      second_uop.source_reg[0]==first_uop.destination&&
      first_uop.privilege==second_uop.privilege&&
      second_uop.pc==first_uop.pc+64'(first_uop.length)&&
      first_uop.predicted_pc==second_uop.pc&&
      second_uop.predicted_pc==second_uop.pc+64'(second_uop.length);
  endfunction
endpackage
