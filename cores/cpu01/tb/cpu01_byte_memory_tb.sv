`timescale 1ns/1ps
// Real instructions and public bus transfers. The only internal observation
// checks that a terminal load fault preserves the old register contents.
module cpu01_byte_memory_tb;
  import cpu01_pkg::*;
  localparam logic [31:0] BASE = 32'hffff_fc00;
  localparam logic [31:0] PATTERN = 32'hff80_7f01;
  localparam logic [31:0] DATA = 32'h7f80_f1a5;
  logic clk, rst_n = 0, ready = 0, valid = 0, error = 0;
  logic req, instr, write, consume, halted;
  logic [31:0] address, payload, reply = 0, trap_pc, cause, tval;
  logic [3:0] strobes;
  logic [63:0] cycles, instret, order = 0;
  cpu01_retire_t retired;
  logic [31:0] pc = 0, memory;
  int delay = 0, stores = 0, reads = 0, faults = 0;
  initial begin
    clk = 0;
    forever #5 clk = !clk;
  end

  cpu01_core dut (
    .clk_i(clk), .rst_ni(rst_n), .mem_req_valid_o(req), .mem_req_ready_i(ready),
    .mem_req_addr_o(address), .mem_req_write_o(write), .mem_req_wdata_o(payload),
    .mem_req_wstrb_o(strobes), .mem_req_instr_o(instr), .mem_rsp_valid_i(valid),
    .mem_rsp_ready_o(consume), .mem_rsp_rdata_i(reply), .mem_rsp_error_i(error),
    .halted_o(halted), .trap_pc_o(trap_pc), .trap_cause_o(cause), .trap_value_o(tval),
    .cycle_o(cycles), .instret_o(instret), .retire_o(retired)
  );

  task automatic restart();
    rst_n = 0;
    repeat (2) @(negedge clk);
    pc = 0;
    order = 0;
    rst_n = 1;
    #1;
  endtask

  task automatic transfer(input bit fetch, input logic [3:0] mask,
                          input logic [31:0] data, response, input bit fault);
    // Sample both the held offer and the transfer edge.
    for (int k = 0; k <= delay; k++) begin
      ready = (k == delay);
      #1;
      if (!req || instr != fetch || address !== (fetch ? pc : BASE) ||
          write != (mask != 0) || strobes !== mask || payload !== data || consume)
        $fatal(1,"BYTE_OFFER pc=%h addr=%h mask=%h data=%h", pc,address,strobes,payload);
      @(negedge clk);
      if (retired.valid) $fatal(1,"BYTE_PREMATURE_RETIRE");
    end
    ready = 0;
    for (int k = 0; k <= delay; k++) begin
      valid = (k == delay);
      reply = response;
      if (!fetch && mask == 0 && reads == 0 && $test$plusargs("CORRUPT_READ"))
        reply[0] = !response[0];
      error = fault && valid;
      #1;
      if (req || !consume || retired.valid) $fatal(1,"BYTE_OWNER pc=%h",pc);
      @(negedge clk);
    end
    valid = 0;
    error = 0;
    if (!fetch && mask != 0) begin
      stores++;
      for (int b = 0; b < 4; b++)
        if (mask[b]) memory[8*b +: 8] = data[8*b +: 8];
      if (stores == 1 && $test$plusargs("CORRUPT_NEIGHBOR"))
        memory[31] = !memory[31];
    end
    if (!fetch && mask == 0) reads++;
  endtask

  task automatic execute(input logic [31:0] insn, input logic [4:0] rd,
                         input logic [31:0] value, effective,
                         input logic [3:0] rmask, wmask,
                         input logic [31:0] wdata, input bit fault);
    cpu01_retire_t expected;
    expected = '0;
    expected.valid = 1;
    expected.order = order;
    expected.pc = pc;
    expected.insn = insn;
    expected.next_pc = pc + 4;
    expected.rd_we = rd != 0;
    expected.rd_addr = rd;
    expected.rd_wdata = value;
    transfer(1, 0, 0, insn, 0);
    if (retired.valid || req) $fatal(1,"BYTE_EXECUTE");
    @(negedge clk);
    if (rmask != 0 || wmask != 0) begin
      if (retired.valid) $fatal(1,"BYTE_PREMATURE_DATA");
      if (fault) begin
        expected.trap = 1;
        expected.cause = 5;
        expected.tval = effective;
        expected.next_pc = pc;
      end else begin
        expected.mem_addr = effective;
        expected.mem_rmask = rmask;
        expected.mem_wmask = wmask;
        expected.mem_rdata = rmask != 0 ? memory : 0;
        expected.mem_wdata = wdata;
      end
      transfer(0, wmask, wdata, memory, fault);
    end
    if (!fault) order++;
    if (retired !== expected || instret !== order || halted !== fault)
      $fatal(1,"BYTE_RETIRE pc=%h expected=%h got=%h",pc,expected,retired);
    if (fault) begin
      if (trap_pc !== pc || cause !== 5 || tval !== effective || dut.gpr_q[3] !== 32'h55)
        $fatal(1,"BYTE_FAULT_DESTINATION");
      faults++;
    end
    pc = expected.next_pc;
  endtask

  function automatic logic [3:0] lanes(input int bytes, lane);
    logic [3:0] result;
    result = 0;
    for (int k = 0; k < bytes; k++) result[lane+k] = 1;
    return result;
  endfunction

  task automatic load(input int kind, lane, input bit fault);
    int bytes;
    logic [31:0] value;
    bytes = 1 << (kind & 3);
    value = 0;
    for (int k = 0; k < bytes; k++) value[8*k +: 8] = memory[8*(lane+k) +: 8];
    if (kind < 4 && value[bytes*8-1])
      for (int b = bytes; b < 4; b++) value[8*b +: 8] = 8'hff;
    execute({12'(lane),5'd1,3'(kind),5'd3,7'h03}, fault ? 0 : 3, fault ? 0 : value,
            BASE + lane, lanes(bytes,lane), 0, 0, fault);
  endtask

  initial begin : run
    int bytes, size;
    logic [31:0] sample, source, reference;
    logic [3:0] mask;
    void'($value$plusargs("DELAY=%d",delay));
    restart();
    execute(32'hc000_0093,1,BASE,0,0,0,0,0); // addi x1,x0,-1024
    execute(32'h7f80_f137,2,32'h7f80_f000,0,0,0,0,0);
    execute(32'h1a51_0113,2,DATA,0,0,0,0,0);

    for (int kind = 0; kind <= 5; kind++) if (kind != 3) begin
      bytes = 1 << (kind & 3);
      for (int lane = 0; lane < 4; lane += bytes) begin
        for (int cls = 0; cls < 5; cls++) begin
          case (cls)
            0: sample = 0;
            1: sample = 1;
            2: sample = (32'd1 << (8*bytes-1)) - 1;
            3: sample = 32'd1 << (8*bytes-1);
            default: sample = '1;
          endcase
          memory = PATTERN;
          for (int b = 0; b < bytes; b++) memory[8*(b+lane) +: 8] = sample[8*b +: 8];
          load(kind,lane,0);
          $display("BYTE_LOAD kind=%0d lane=%0d class=%0d",kind,lane,cls);
        end
        for (int sk = 0; sk <= 2; sk++) begin
          size = 1 << sk;
          for (int offset = 0; offset < 4; offset += size) begin
            for (int same = 0; same < 2; same++) begin
              source = same != 0 ? BASE : DATA;
              mask = lanes(size,offset);
              memory = PATTERN;
              reference = PATTERN;
              for (int b = 0; b < size; b++) reference[8*(offset+b) +: 8] = source[8*b +: 8];
              execute({7'b0,same != 0 ? 5'd1 : 5'd2,5'd1,3'(sk),5'(offset),7'h23},
                      0,0,BASE+offset,0,mask,source << (8*offset),0);
              load(kind,lane,0);
              if (memory !== reference) $fatal(1,"BYTE_NEIGHBOR");
              $display("BYTE_STORE kind=%0d lane=%0d mask=%0d load=%0d offset=%0d alias=%0d",
                       sk,offset,mask,kind,lane,same);
            end
          end
        end
      end
    end
    for (int kind = 0; kind <= 5; kind++) if (kind != 3) begin
      for (int lane = 0; lane < 4; lane += 1 << (kind & 3)) begin
        restart();
        execute(32'hc000_0093,1,BASE,0,0,0,0,0);
        execute(32'h0550_0193,3,32'h55,0,0,0,0,0);
        load(kind,lane,1);
        $display("BYTE_FAULT kind=%0d lane=%0d",kind,lane);
      end
    end
    if (reads != 260 || stores != 182 || faults != 13) $fatal(1,"BYTE_COUNTS");
    $display("CPU01_BYTE_PASS delay=%0d reads=%0d writes=%0d faults=%0d",delay,reads,stores,faults);
    $finish;
  end
endmodule
