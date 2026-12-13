`timescale 1ns/1ps
// Drive real instructions through the complete pipeline. No DUT state is
// forced. The instruction-at-a-time oracle owns separate register/byte state.
module cpu02_forwarding_matrix_tb;
  import cpu01_pkg::*;
  import cpu01_ref_pkg::*;
  import cpu02_pkg::*;

  logic clk;
  always #5 clk <= ~clk;
  logic rst_n;
  logic iv, ir, rv, rr;
  logic [31:0] ia, iw;
  logic dv, dw, dr, drv;
  logic [31:0] da, dd, dq;
  logic [3:0] ds;
  logic halted;
  /* verilator lint_off UNUSEDSIGNAL */
  logic [31:0] trap_pc, trap_cause, trap_value;
  logic [63:0] cycles, instret;
  cpu02_debug_t debug_data;
  /* verilator lint_on UNUSEDSIGNAL */
  cpu01_retire_t retired;
  cpu01_reference reference;
  bit [7:0] bytes [2048];
  bit ipending, dpending;
  bit [31:0] instruction_word, data_word;
  int unsigned delay_left, response_delay;
  int unsigned accepted_loads, accepted_stores, responses;
  int unsigned comparisons, scenarios, consumer_retirements;
  int unsigned source_port, match_mask, destination_zero, stall_mode;
  int unsigned antecedents, captures;
  bit saw_wait, saw_drain, saw_capture;
  int unsigned expected_forward;
  bit [31:0] expected_value;

  cpu02_core dut (
    .clk_i(clk), .rst_ni(rst_n), .imem_req_valid_o(iv),
    .imem_req_ready_i(ir), .imem_req_addr_o(ia), .imem_rsp_valid_i(rv),
    .imem_rsp_ready_o(rr), .imem_rsp_rdata_i(iw), .imem_rsp_error_i(1'b0),
    .dmem_req_valid_o(dv), .dmem_req_ready_i(1'b1), .dmem_req_addr_o(da),
    .dmem_req_write_o(dw), .dmem_req_wdata_o(dd), .dmem_req_wstrb_o(ds),
    .dmem_rsp_valid_i(drv), .dmem_rsp_ready_o(dr), .dmem_rsp_rdata_i(dq),
    .dmem_rsp_error_i(1'b0), .halted_o(halted), .trap_pc_o(trap_pc),
    .trap_cause_o(trap_cause), .trap_value_o(trap_value), .cycle_o(cycles),
    .instret_o(instret), .retire_o(retired), .debug_o(debug_data)
  );

  assign rv = rst_n && ipending;
  assign ir = !ipending || rr;
  assign iw = instruction_word;
  assign drv = rst_n && dpending && delay_left == 0;
  assign dq = data_word;

  function automatic bit [31:0] word_at(input bit [31:0] address);
    if (address > 2044) $fatal(1, "CPU02_MATRIX_ADDRESS: out of range");
    return {bytes[address+3], bytes[address+2], bytes[address+1], bytes[address]};
  endfunction

  task automatic put_word(input int unsigned address, input bit [31:0] value);
    for (int b=0; b<4; b++) bytes[address+b] = value[8*b +: 8];
    reference.put_word(address, value);
  endtask

  function automatic bit [31:0] addi(input bit [4:0] rd, input bit [4:0] rs, input bit [11:0] value);
    return {value,rs,3'b000,rd,7'h13};
  endfunction

  // Each bus response belongs to its own prior acceptance. Old instruction
  // ownership is consumed before simultaneous replacement acceptance.
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ipending <= 0; dpending <= 0; instruction_word <= 0;
      data_word <= 0; delay_left <= 0;
      accepted_loads <= 0; accepted_stores <= 0; responses <= 0;
    end else begin
      if (rv && rr) ipending <= 0;
      if (iv && ir) begin
        if (ipending && !(rv && rr))
          $fatal(1,"CPU02_MATRIX_FETCH: two accepted owners");
        ipending <= 1; instruction_word <= word_at(ia);
      end
      if (dpending && delay_left != 0) delay_left <= delay_left-1;
      if (drv && dr) begin dpending <= 0; responses <= responses+1; end
      if (dv) begin
        if (dpending) $fatal(1,"CPU02_MATRIX_DATA: duplicate data acceptance");
        dpending <= 1;
        delay_left <= dw ? 0 : response_delay;
        data_word <= dw ? 0 : word_at(da);
        if (dw) begin
          if (da != 32'h500 || ds != 4'hf || dd != expected_value || accepted_stores != 0)
            $fatal(1,"CPU02_MATRIX_STORE: wrong or repeated architectural write");
          for (int b=0; b<4; b++) if (ds[b]) bytes[da+b] <= dd[8*b +: 8];
          accepted_stores <= accepted_stores+1;
        end else begin
          if (da != 32'h400 || accepted_loads != 0)
            $fatal(1,"CPU02_MATRIX_LOAD: unexpected or duplicate load");
          accepted_loads <= accepted_loads+1;
        end
      end
    end
  end

  // Measure the requested coincidence from the live stage identities. The
  // static encoded destinations include x0; zero is never an eligible writer.
  /* verilator lint_off BLKSEQ */
  /* verilator lint_off SYNCASYNCNET */
  always @(posedge clk) begin
    if (rst_n && debug_data.stage_valid[2] && debug_data.ex_pc == 36) begin
      if (debug_data.stage_valid[3] && debug_data.mem_pc == 32 &&
          debug_data.stage_valid[4] && debug_data.wb_pc == 28) begin
        int unsigned selected;
        bit [4:0] consumer_source;
        consumer_source = source_port == 0 ? debug_data.ex_insn[19:15] : debug_data.ex_insn[24:20];
        if ((debug_data.wb_insn[11:7] == consumer_source) != ((match_mask & 1) != 0) ||
            (debug_data.mem_insn[11:7] == consumer_source) != ((match_mask & 2) != 0))
          $fatal(1,"CPU02_MATRIX_MATCH: encoded match antecedent absent");
        selected = source_port == 0 ? int'(debug_data.forward_rs1) : int'(debug_data.forward_rs2);
        if (selected != expected_forward || debug_data.ex_stall != (stall_mode != 0) ||
            debug_data.load_use_stall != (stall_mode != 0 && destination_zero == 0 && (match_mask & 2) != 0))
          $fatal(1,"CPU02_FORWARD_PRIORITY: incorrect observed source or stall");
        antecedents++;
      end
      if (debug_data.ex_stall) begin
        saw_wait = 1;
        if (debug_data.wb_fire) saw_drain = 1;
      end
      if (debug_data.ex_fire) begin saw_capture=1; captures++; end
    end
  end
  /* verilator lint_on SYNCASYNCNET */
  /* verilator lint_on BLKSEQ */

  task automatic scenario(input int source_id, input int matches_i, input int zero_id, input int waiting);
    bit [4:0] older_rd, younger_rd, src;
    bit finished;
    cpu01_retire_t expected;
    @(negedge clk); rst_n=0;
    repeat (2) @(negedge clk);
    reference = new();
    foreach (bytes[b]) bytes[b]=0;
    source_port=unsigned'(source_id);match_mask=unsigned'(matches_i);
    destination_zero=unsigned'(zero_id);stall_mode=unsigned'(waiting);
    antecedents=0;captures=0;consumer_retirements=0;
    saw_wait=0;saw_drain=0;saw_capture=0;
    response_delay=waiting == 0 ? 0 : 12;
    src=zero_id != 0 ? 0 : 5;
    older_rd=(matches_i & 1) != 0 ? src : 6;
    younger_rd=(matches_i & 2) != 0 ? src : 7;
    expected_value=zero_id != 0 ? 0 : ((matches_i & 2) != 0 ? 456 : ((matches_i & 1) != 0 ? 123 : 11));
    expected_forward=0;
    if (zero_id == 0) begin
      if ((matches_i & 2) != 0) expected_forward=waiting == 0 ? 2 : 0;
      else if ((matches_i & 1) != 0) expected_forward=1;
    end
    put_word(0, addi(5,0,11));
    put_word(4, addi(6,0,33));
    put_word(8, addi(7,0,55));
    put_word(12, addi(8,0,1024));
    put_word(16, addi(0,0,0));put_word(20, addi(0,0,0));put_word(24, addi(0,0,0));
    put_word(28, addi(5'(older_rd),0,123));
    put_word(32, waiting == 0 ? addi(5'(younger_rd),0,456) : {12'b0,5'd8,3'b010,5'(younger_rd),7'h03});
    put_word(36, {7'b0,5'(source_id == 0 ? 0 : src),5'(source_id == 0 ? src : 0),3'b000,5'd9,7'h33});
    put_word(40, {7'h28,5'd9,5'd0,3'b010,5'd0,7'h23}); // sw x9,0x500(x0)
    put_word(44, 32'h00100073);
    put_word(1024, 456);
    finished=0;
    rst_n=1;
    for (int tick=0; tick<300; tick++) begin
      @(negedge clk);
      if (retired.valid) begin
        expected=reference.step();comparisons++;
        if (retired !== expected)
          $fatal(1,"CPU02_MATRIX_RETIRE: pc=%0d expected=%h observed=%h",expected.pc,expected,retired);
        if (retired.pc == 36) begin
          if (!retired.rd_we || retired.rd_addr != 9 || retired.rd_wdata != expected_value)
            $fatal(1,"CPU02_MATRIX_VALUE: newest older value was not retired");
          consumer_retirements++;
        end
      end
      if (halted) begin finished=1;break;end
    end
    if (!finished || !reference.halted || trap_pc != 44 || trap_cause != 3 || instret != 11)
      $fatal(1,"CPU02_MATRIX_TERMINAL: program did not terminate precisely");
    if (antecedents != 1 || captures != 1 || consumer_retirements != 1 || !saw_capture ||
        saw_wait != (waiting != 0) || saw_drain != (waiting != 0))
      $fatal(1,"CPU02_MATRIX_WITNESS: missing or repeated priority/capture/stall coincidence");
    if (accepted_loads != unsigned'(waiting) || accepted_stores != 1 ||
        responses != accepted_loads+accepted_stores || dpending || ipending)
      $fatal(1,"CPU02_MATRIX_OWNERSHIP: outstanding or missing transaction");
    foreach (bytes[b]) if (bytes[b] !== reference.memory[b])
      $fatal(1,"CPU02_MATRIX_BYTES: byte memory differs at %0d",b);
    $display("CPU02_FORWARD_CELL source=%0d matches=%0d zero=%0d stalled=%0d forward=%0d antecedents=%0d captures=%0d retirements=%0d value=%08h",
      source_id,matches_i,zero_id,waiting,expected_forward,antecedents,captures,consumer_retirements,expected_value);
    scenarios++;
  endtask

  initial begin
    clk=0;rst_n=0;
    comparisons=0;scenarios=0;reference=new();
    for (int s=0; s<2; s++)
      for (int m=0; m<4; m++)
        for (int z=0; z<2; z++)
          for (int w=0; w<2; w++) scenario(s,m,z,w);
    if (scenarios != 32 || comparisons != 384)
      $fatal(1,"CPU02_MATRIX_COUNT: incomplete Cartesian product");
    $display("CPU02_FORWARD_MATRIX_PASS cells=32 compared_retirements=384");
    $finish;
  end
endmodule
