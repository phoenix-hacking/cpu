`timescale 1ns/1ps
// Finite CPU1 ISA/EEI products. All state changes use public instructions and
// bus handshakes; internal reads only check the complete architectural GPR bank.
module cpu01_backlog3_tb;
  import cpu01_pkg::*;
  logic clk, rst_n = 0, ready = 0, valid = 0, error = 0;
  initial begin clk=0; forever #5 clk=!clk; end
  logic req, instr, write, consume, halted;
  logic [31:0] address, payload, reply = 0, trap_pc, cause, tval;
  logic [3:0] strobes;
  logic [63:0] cycles, instret, order = 0;
  cpu01_retire_t retired;
  logic [31:0] pc = 0, registers[32];
  int accept_delay = 0, response_delay = 0, delay = 0, compared = 0, data_requests = 0, fence_cases = 0;
  int matrix_cells=0,failed_accesses=0;
  cpu01_core dut (
    .clk_i(clk), .rst_ni(rst_n), .mem_req_valid_o(req), .mem_req_ready_i(ready),
    .mem_req_addr_o(address), .mem_req_write_o(write), .mem_req_wdata_o(payload),
    .mem_req_wstrb_o(strobes), .mem_req_instr_o(instr), .mem_rsp_valid_i(valid),
    .mem_rsp_ready_o(consume), .mem_rsp_rdata_i(reply), .mem_rsp_error_i(error),
    .halted_o(halted), .trap_pc_o(trap_pc), .trap_cause_o(cause), .trap_value_o(tval),
    .cycle_o(cycles), .instret_o(instret), .retire_o(retired));

  function automatic logic [31:0] iword(input int imm, rs1, f3, rd, opcode = 'h13);
    return {12'(imm),5'(rs1),3'(f3),5'(rd),7'(opcode)};
  endfunction
  function automatic logic [31:0] rword(input int f7, rs2, rs1, f3, rd);
    return {7'(f7),5'(rs2),5'(rs1),3'(f3),5'(rd),7'h33};
  endfunction
  function automatic logic [31:0] arithmetic(input int op,input logic [31:0] a,b);
    case(op)
      0:return a+b; 1:return a-b; 2:return a<<b[4:0];
      3:return 32'($signed(a)<$signed(b)); 4:return 32'(a<b);
      5:return a^b; 6:return a>>b[4:0]; 7:return 32'($signed(a)>>>b[4:0]);
      8:return a|b; default:return a&b;
    endcase
  endfunction
  task automatic restart;
    ready=0; valid=0; error=0; rst_n=0;
    repeat(2) @(negedge clk);
    pc=0; order=0; foreach(registers[r]) registers[r]=0;
    rst_n=1; #1;
  endtask
  task automatic transfer(input bit fetch,input logic [31:0] addr,data,response,
                           input logic [3:0] mask,input bit failed);
    for(int k=0;k<=accept_delay;k++) begin
      ready=k==accept_delay; #1;
      if(!req || instr!=fetch || address!==addr || write!=(mask!=0) ||
         payload!==data || strobes!==mask || consume)
        $fatal(1,"CPU01_B3_BUS pc=%h fetch=%0d address=%h expected=%h",pc,fetch,address,addr);
      @(negedge clk);
      if(retired.valid) $fatal(1,"CPU01_B3_EARLY_RETIRE");
    end
    ready=0;
    for(int k=0;k<=response_delay;k++) begin
      valid=k==response_delay; reply=response; error=failed && valid; #1;
      if(req || !consume || retired.valid) $fatal(1,"CPU01_B3_OWNER");
      @(negedge clk);
    end
    valid=0; error=0;
    if(!fetch) data_requests++;
  endtask
  task automatic execute(input logic [31:0] word,next_pc,input int rd,
      input logic [31:0] value, effective = 0,input logic [3:0] rmask = 0,wmask = 0,
      input logic [31:0] wdata = 0,input bit trap = 0,input logic [31:0] code = 0,bad = 0,input bit fetch_error=0);
    cpu01_retire_t expected, observed;
    expected='0; expected.valid=1; expected.order=order;
    expected.pc=pc; expected.insn=fetch_error ? 0 : word; expected.next_pc=trap ? pc : next_pc;
    expected.rd_we=!trap && rd!=0; expected.rd_addr=expected.rd_we ? 5'(rd) : 0;
    expected.rd_wdata=expected.rd_we ? value : 0;
    expected.trap=trap; expected.cause=code; expected.tval=bad;
    if(!trap) begin
      expected.mem_addr=effective; expected.mem_rmask=rmask; expected.mem_wmask=wmask;
      expected.mem_rdata=rmask!=0 ? 32'hf1807fa5 : 0; expected.mem_wdata=wdata;
    end
    transfer(1,pc,0,word,0,fetch_error);
    if(!fetch_error) begin
      if(req || retired.valid) $fatal(1,"CPU01_B3_EXECUTE");
      @(negedge clk);
    end
    if(!fetch_error && (rmask!=0 || wmask!=0))
      transfer(0,{effective[31:2],2'b0},wdata,32'hf1807fa5,wmask,trap);
    observed=retired;
    if($test$plusargs("CORRUPT_ALU") && word[6:0]==7'h33 && !trap) observed.rd_wdata^=1;
    if($test$plusargs("CORRUPT_BRANCH") && word[6:0]==7'h63 && !trap) observed.next_pc^=4;
    if(observed!==expected)
      $fatal(1,"CPU01_B3_RETIRE word=%h expected=%h observed=%h",word,expected,observed);
    if(!trap) begin order++; if(rd!=0) registers[rd]=value; end
    if(instret!==order || halted!==trap) $fatal(1,"CPU01_B3_COUNT");
    foreach(registers[r]) if(dut.gpr_q[r]!==registers[r]) $fatal(1,"CPU01_B3_GPR r=%0d",r);
    if(trap && (req || trap_pc!==pc || cause!==code || tval!==bad)) $fatal(1,"CPU01_B3_TRAP");
    if(word[6:0]==7'h0f && !trap && (req && !instr || consume)) $fatal(1,"CPU01_B3_FENCE_OWNER");
    pc=expected.next_pc; compared++;
    if(trap) begin
      failed_accesses++;
      repeat(3)begin @(negedge clk);if(req || retired.valid || !halted)$fatal(1,"CPU01_B3_TERMINAL");end
    end
  endtask
  function automatic logic [31:0] swords(input logic [31:0] k,input int f3=0);
    return {k[11:5],5'd2,5'd1,3'(f3),k[4:0],7'h23};
  endfunction
  function automatic logic [31:0] bwords(input logic [31:0] k);
    return {k[12],k[10:5],5'd0,5'd0,3'b000,k[4:1],k[11],7'h63};
  endfunction
  function automatic logic [31:0] jwords(input logic [31:0] k);
    return {k[20],k[10:1],k[11],k[19:12],5'd3,7'h6f};
  endfunction
  function automatic logic [31:0] decoded(input logic [31:0] w,input int fmt);
    logic [31:0] v;
    case(fmt)
      0:v={{20{w[31]}},w[31:20]};
      1:v={{20{w[31]}},w[31:25],w[11:7]};
      2:v={{19{w[31]}},w[31],w[7],w[30:25],w[11:8],1'b0};
      3,4:v={w[31:12],12'b0};
      default:v={{11{w[31]}},w[31],w[19:12],w[20],w[30:21],1'b0};
    endcase
    return v;
  endfunction
  task automatic setreg(input int r,input logic [31:0] v);
    logic [31:0] top;
    top=(v+32'h800)&32'hfffff000;
    execute({top[31:12],5'(r),7'h37},pc+4,r,top);
    execute(iword(int'(v-top),r,0,r),pc+4,r,v);
  endtask
  task automatic at_pc(input logic [31:0] new_pc);
    setreg(31,new_pc);execute(iword(0,31,0,0,'h67),new_pc,0,0);
  endtask

  function automatic int f3for(input int op);
    case(op) 0,1:return 0;2:return 1;3:return 2;4:return 3;5:return 4;6,7:return 5;8:return 6;default:return 7;endcase
  endfunction
  function automatic logic [31:0] value(input int k);
    case(k)
      0:return 0;1:return 1;2:return 32'hffffffff;3:return 32'h80000000;
      4:return 32'h7fffffff;5:return 31;6:return 32;7:return 32'hfffffffe;
      8:return 32'h80000001;9:return 32'h7ffffffe;10:return 32'h0000ffff;default:return 32'hffff0000;
    endcase
  endfunction
  task automatic alu_matrix;
    logic [31:0] a,b,w;int rd,k;
    for(int immediate=0;immediate<2;immediate++)for(int op=0;op<10;op++)begin
      if(immediate!=0&&op==1)continue;
      for(int ai=0;ai<12;ai++)for(int bi=0;bi<(immediate!=0?8:12);bi++)for(int zero=0;zero<2;zero++)begin
        restart();a=value(ai);b=value(bi);rd=zero!=0?0:5;
        if(immediate!=0)begin
          if(op==2||op==6||op==7)case(bi)0:k=0;1:k=1;2:k=7;3:k=8;4:k=15;5:k=16;6:k=30;default:k=31;endcase
          else case(bi)0:k=-2048;1:k=-1;2:k=0;3:k=1;4:k=2;5:k=1023;6:k=2046;default:k=2047;endcase
          b=32'(k);w=iword(k+(op==7?1024:0),1,f3for(op),rd);
        end else w=rword(op==1||op==7?32:0,2,1,f3for(op),rd);
        setreg(1,a);setreg(2,b);
        execute(w,pc+4,rd,arithmetic(op,a,b));
        $display("CPU01_B3_CELL matrix=alu immediate=%0d op=%0d a=%0d b=%0d zero=%0d hits=1",immediate,op,ai,bi,zero);matrix_cells++;
      end
    end
  endtask
  function automatic bit condition(input int kind,input logic [31:0] a,b);
    case(kind)0:return a==b;1:return a!=b;2:return $signed(a)<$signed(b);3:return $signed(a)>=$signed(b);4:return a<b;default:return a>=b;endcase
  endfunction
  task automatic branch_matrix;
    logic [31:0] a,b,k,w,target;bit taken,misalign;int f3;
    for(int kind=0;kind<6;kind++)for(int ai=0;ai<12;ai++)for(int bi=0;bi<12;bi++)
    for(int backwards=0;backwards<2;backwards++)for(int alignment=0;alignment<2;alignment++)begin
      restart();a=value(ai);b=value(bi);setreg(1,a);setreg(2,b);k=32'(backwards!=0?-8:8)+32'(alignment*2);
      case(kind)0:f3=0;1:f3=1;2:f3=4;3:f3=5;4:f3=6;default:f3=7;endcase
      w={k[12],k[10:5],5'd2,5'd1,3'(f3),k[4:1],k[11],7'h63};
      taken=condition(kind,a,b);target=pc+k;misalign=taken&&alignment!=0;
      execute(w,taken?target:pc+4,0,0,0,0,0,0,misalign,0,misalign?target:0);
      $display("CPU01_B3_CELL matrix=branch kind=%0d a=%0d b=%0d backwards=%0d alignment=%0d taken=%0d disagreement=%0d hits=1",kind,ai,bi,backwards,alignment,taken,($signed(a)<$signed(b))!=(a<b));matrix_cells++;
    end
  endtask
  task automatic channel_matrix;
    int choices[4];int accept,response;
    choices='{0,1,3,31};
    for(int kind=0;kind<3;kind++)for(int ad=0;ad<4;ad++)for(int rd=0;rd<4;rd++)begin
      accept_delay=0;response_delay=0;restart();setreg(1,32'h100);setreg(2,32'hfedcba98);
      accept=choices[ad];response=choices[rd];accept_delay=accept;response_delay=response;
      case(kind)
        0:execute(iword(7,1,0,5),pc+4,5,32'h107);
        1:execute(iword(0,1,2,5,3),pc+4,5,32'hf1807fa5,32'h100,15,0,0);
        default:execute(swords(0,2),pc+4,0,0,32'h100,0,15,32'hfedcba98);
      endcase
      $display("CPU01_B3_CELL matrix=channel kind=%0d accept=%0d response=%0d hits=1",kind,accept,response);matrix_cells++;
    end
  endtask
  initial begin
    void'($value$plusargs("DELAY=%d",delay));accept_delay=delay;response_delay=delay;
    alu_matrix();branch_matrix();channel_matrix();
    $display("CPU01_B3_PASS cells=%0d compared=%0d data=%0d faults=%0d delay=%0d",matrix_cells,compared,data_requests,failed_accesses,delay);$finish;
  end
  initial begin #1000000000;$fatal(1,"CPU01_B3_TIMEOUT");end
endmodule
