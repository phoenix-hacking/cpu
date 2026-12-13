`timescale 1ns/1ps
// Finite CPU1 ISA/EEI products. All state changes use public instructions and
// bus handshakes; internal reads only check the complete architectural GPR bank.
module cpu01_contract_tb;
  import cpu01_pkg::*;
  logic clk, rst_n = 0, ready = 0, valid = 0, error = 0;
  initial begin clk=0; forever #5 clk=!clk; end
  logic req, instr, write, consume, halted;
  logic [31:0] address, payload, reply = 0, trap_pc, cause, tval;
  logic [3:0] strobes;
  logic [63:0] cycles, instret, order = 0;
  cpu01_retire_t retired;
  logic [31:0] pc = 0, registers[32];
  int delay = 0, compared = 0, data_requests = 0, fence_cases = 0;
  int zero_cells = 0, illegal_cells = 0, illegal_trials = 0;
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
    for(int k=0;k<=delay;k++) begin
      ready=k==delay; #1;
      if(!req || instr!=fetch || address!==addr || write!=(mask!=0) ||
         payload!==data || strobes!==mask || consume)
        $fatal(1,"CONTRACT_BUS pc=%h fetch=%0d address=%h expected=%h",pc,fetch,address,addr);
      @(negedge clk);
      if(retired.valid) $fatal(1,"CONTRACT_EARLY_RETIRE");
    end
    ready=0;
    for(int k=0;k<=delay;k++) begin
      valid=k==delay; reply=response; error=failed && valid; #1;
      if(req || !consume || retired.valid) $fatal(1,"CONTRACT_OWNER");
      @(negedge clk);
    end
    valid=0; error=0;
    if(!fetch) data_requests++;
  endtask
  task automatic execute(input logic [31:0] word,next_pc,input int rd,
      input logic [31:0] value, effective = 0,input logic [3:0] rmask = 0,wmask = 0,
      input logic [31:0] wdata = 0,input bit trap = 0,input logic [31:0] code = 0,bad = 0);
    cpu01_retire_t expected, observed;
    expected='0; expected.valid=1; expected.order=order;
    expected.pc=pc; expected.insn=word; expected.next_pc=trap ? pc : next_pc;
    expected.rd_we=!trap && rd!=0; expected.rd_addr=expected.rd_we ? 5'(rd) : 0;
    expected.rd_wdata=expected.rd_we ? value : 0;
    expected.trap=trap; expected.cause=code; expected.tval=bad;
    if(!trap) begin
      expected.mem_addr=effective; expected.mem_rmask=rmask; expected.mem_wmask=wmask;
      expected.mem_rdata=rmask!=0 ? 32'hf1807fa5 : 0; expected.mem_wdata=wdata;
    end
    transfer(1,pc,0,word,0,0);
    if(req || retired.valid) $fatal(1,"CONTRACT_EXECUTE");
    @(negedge clk);
    if(rmask!=0 || wmask!=0)
      transfer(0,{effective[31:2],2'b0},wdata,32'hf1807fa5,wmask,trap);
    observed=retired;
    if($test$plusargs("CORRUPT_X0_OBSERVATION") && word[6:0]==7'h03 && word[11:7]==0)
      observed.rd_we=1;
    if($test$plusargs("CORRUPT_FENCE_OBSERVATION") && word[6:0]==7'h0f)
      observed.mem_wmask=15;
    if($test$plusargs("CORRUPT_ILLEGAL_OBSERVATION") && trap && code==2)
      observed.cause=3;
    if(observed!==expected)
      $fatal(1,"CONTRACT_RETIRE word=%h expected=%h observed=%h",word,expected,observed);
    if(!trap) begin order++; if(rd!=0) registers[rd]=value; end
    if(instret!==order || halted!==trap) $fatal(1,"CONTRACT_COUNT");
    foreach(registers[r]) if(dut.gpr_q[r]!==registers[r]) $fatal(1,"CONTRACT_GPR r=%0d",r);
    if(trap && (req || trap_pc!==pc || cause!==code || tval!==bad)) $fatal(1,"CONTRACT_TRAP");
    if(word[6:0]==7'h0f && !trap && (req && !instr || consume)) $fatal(1,"CONTRACT_FENCE_OWNER");
    pc=expected.next_pc; compared++;
  endtask
  task automatic setup;
    restart(); execute(iword(256,0,0,1),4,1,256);
    execute(iword(15,0,0,2),8,2,15);
  endtask
  task automatic zero_case(input int op,role,input bit failed);
    int rd,s1,s2,index,f3,imm;
    logic [31:0] a,b,word,value,target;
    logic [3:0] mask;
    bit take;
    setup(); rd=(role&1)!=0 ? 0 : 3; s1=(role&2)!=0 ? 0 : 1; s2=(role&4)!=0 ? 0 : 2;
    a=registers[s1]; b=registers[s2]; target=pc+4; value=0; mask=0;
    if(op<10) begin
      case(op) 0,1:f3=0; 2:f3=1; 3:f3=2; 4:f3=3; 5:f3=4; 6,7:f3=5; 8:f3=6; default:f3=7; endcase
      word=rword((op==1 || op==7) ? 32 : 0,s2,s1,f3,rd);
      value=arithmetic(op,a,b); execute(word,target,rd,value);
    end else if(op<19) begin
      index=op-10; if(index>=1) index++;
      case(index) 0:f3=0; 2:f3=1; 3:f3=2; 4:f3=3; 5:f3=4; 6,7:f3=5; 8:f3=6; default:f3=7; endcase
      imm=(index==2 || index==6 || index==7) ? 1 : -1;
      word=iword(index==7 ? 1025 : imm,s1,f3,rd);
      execute(word,target,rd,arithmetic(index,a,32'(imm)));
    end else case(op)
      19:execute({20'hfedcb,5'(rd),7'h37},target,rd,32'hfedcb000);
      20:execute({20'hfedcb,5'(rd),7'h17},target,rd,pc+32'hfedcb000);
      21:execute({20'h00800,5'(rd),7'h6f},pc+8,rd,pc+4);
      22:execute(iword(8,s1,0,rd,'h67),a+8,rd,pc+4);
      23,24,25,26,27,28:begin
        f3=op-23; if(f3>=2) f3+=2;
        case(f3) 0:take=a==b; 1:take=a!=b; 4:take=$signed(a)<$signed(b);
          5:take=$signed(a)>=$signed(b); 6:take=a<b; default:take=a>=b; endcase
        execute({7'd0,5'(s2),5'(s1),3'(f3),5'd8,7'h63},take ? pc+8 : target,0,0);
      end
      29,30,31,32,33:begin
        f3=op-29; if(f3>=3)f3++;
        case(f3) 0:begin value=32'hffffffa5;mask=1;end
          1:begin value=32'h00007fa5;mask=3;end 2:begin value=32'hf1807fa5;mask=15;end
          4:begin value=32'ha5;mask=1;end default:begin value=32'h7fa5;mask=3;end endcase
        execute(iword(0,s1,f3,rd,'h03),target,rd,value,a,mask,0,0,failed,failed ? 5 : 0,failed ? a : 0);
      end
      default:begin
        f3=op-34; mask=f3==0 ? 1 : (f3==1 ? 3 : 15);
        execute({7'd0,5'(s2),5'(s1),3'(f3),5'd0,7'h23},target,0,0,a,0,mask,b,
                failed,failed ? 7 : 0,failed ? a : 0);
      end
    endcase
    $display("CPU01_CELL matrix=zero op=%0d role=%0d fault=%0d hits=1",op,role,failed); zero_cells++;
  endtask
  task automatic predecessor(input int kind);
    case(kind)
      0:execute(iword(5,1,0,7),pc+4,7,261);
      1:execute(rword(0,2,1,0,7),pc+4,7,271);
      2:execute(32'h123453b7,pc+4,7,32'h12345000);
      3:execute(32'h12345397,pc+4,7,pc+32'h12345000);
      4:execute(iword(0,1,2,7,3),pc+4,7,32'hf1807fa5,256,15);
      5:execute(32'h0020a023,pc+4,0,0,256,0,15,15);
      6:execute(32'h00001463,pc+4,0,0); // bne x0,x0,+8
      7:execute(32'h004003ef,pc+4,7,pc+4); // jal x7,+4
      default:execute(32'h0ff0000f,pc+4,0,0);
    endcase
  endtask
  task automatic rejected(input logic [31:0] word,input int pre,input int code=2);
    setup(); predecessor(pre);
    execute(word,pc,0,0,0,0,0,0,1,32'(code),code==3 ? pc : (code==2 ? word : 0));
    repeat(2) begin @(negedge clk); if(req || retired.valid || !halted) $fatal(1,"CONTRACT_TERMINAL"); end
    illegal_trials++;
  endtask
  task automatic illegal_matrix(input int pre);
    int count;
    // Each field partition is exhaustive within the other stated fields.
    count=0;
    for(int opcode=0;opcode<128;opcode++)
      if(!(opcode inside {'h37,'h17,'h6f,'h67,'h63,'h03,'h23,'h13,'h33,'h0f,'h73})) begin
        rejected(32'h00000180|32'(opcode),pre);count++;
      end
    $display("CPU01_CELL matrix=illegal class=opcode predecessor=%0d hits=%0d",pre,count);illegal_cells++;
    count=0;
    for(int f7=0;f7<128;f7++)for(int f3=0;f3<8;f3++)
      if(f7!=0 && !(f7==32 && (f3==0 || f3==5))) begin rejected(rword(f7,2,1,f3,3),pre);count++;end
    $display("CPU01_CELL matrix=illegal class=op_funct7 predecessor=%0d hits=%0d",pre,count);illegal_cells++;
    count=0;
    for(int f7=0;f7<128;f7++)begin
      if(f7!=0)begin rejected(iword(f7*32+1,1,1,3),pre);count++;end
      if(f7!=0 && f7!=32)begin rejected(iword(f7*32+1,1,5,3),pre);count++;end
    end
    $display("CPU01_CELL matrix=illegal class=shift_funct7 predecessor=%0d hits=%0d",pre,count);illegal_cells++;
    for(int cls=0;cls<5;cls++)begin
      count=0;
      for(int f3=0;f3<8;f3++)begin
        case(cls)
          0:if(f3==2 || f3==3)begin rejected({7'd0,5'd2,5'd1,3'(f3),5'd8,7'h63},pre);count++;end
          1:if(f3==3 || f3==6 || f3==7)begin rejected(iword(0,1,f3,3,3),pre);count++;end
          2:if(f3>=3)begin rejected({7'd0,5'd2,5'd1,3'(f3),5'd0,7'h23},pre);count++;end
          3:if(f3!=0)begin rejected(iword(8,1,f3,3,'h67),pre);count++;end
          4:if(f3!=0)begin rejected(iword(0,0,f3,0,'h0f),pre);count++;end
        endcase
      end
      $display("CPU01_CELL matrix=illegal class=funct3_%0d predecessor=%0d hits=%0d",cls,pre,count);illegal_cells++;
    end
    count=0;
    for(int imm=2;imm<4096;imm++)begin rejected(iword(imm,0,0,0,'h73),pre);count++;end
    for(int imm=0;imm<2;imm++)for(int fields=1;fields<4;fields++)begin
      rejected(iword(imm,(fields&1)!=0 ? 1 : 0,0,(fields&2)!=0 ? 3 : 0,'h73),pre);count++;
    end
    for(int f3=1;f3<8;f3++)begin rejected(iword('h300,1,f3,3,'h73),pre);count++;end
    $display("CPU01_CELL matrix=illegal class=system predecessor=%0d hits=%0d",pre,count);illegal_cells++;
    rejected(32'h00000073,pre,11);$display("CPU01_CELL matrix=illegal class=ecall predecessor=%0d hits=1",pre);illegal_cells++;
    rejected(32'h00100073,pre,3);$display("CPU01_CELL matrix=illegal class=ebreak predecessor=%0d hits=1",pre);illegal_cells++;
  endtask
  initial begin
    int allowed;
    void'($value$plusargs("DELAY=%d",delay));
    if(!(delay inside {0,3}))$fatal(1,"CONTRACT_CONFIG");
    for(int op=0;op<37;op++)begin
      allowed=op<10 ? 7 : (op<19 ? 3 : (op<22 ? 1 : (op==22 ? 3 : (op<29 ? 6 : (op<34 ? 3 : 6)))));
      for(int role=1;role<=7;role++)if((role&allowed)==role)begin
        zero_case(op,role,0);if(op>=29)zero_case(op,role,1);
      end
    end
    for(int pre=0;pre<9;pre++)illegal_matrix(pre);
    // Every predecessor/successor mask, both actual load/store orderings and
    // both zero/nonzero reserved register-field encodings. External MMIO uses
    // the identical one-credit interface, so I/O masks impose no extra queue.
    for(int pred=0;pred<16;pred++)for(int succ=0;succ<16;succ++)
      for(int before_store=0;before_store<2;before_store++)for(int after_store=0;after_store<2;after_store++)
        for(int fields=0;fields<2;fields++)begin
          setup(); predecessor(before_store==0 ? 4 : 5);
          execute({4'h0,4'(pred),4'(succ),fields!=0 ? 5'd1 : 5'd0,3'd0,fields!=0 ? 5'd3 : 5'd0,7'h0f},pc+4,0,0);
          predecessor(after_store==0 ? 4 : 5);
          $display("CPU01_CELL matrix=fence pred=%0d succ=%0d before=%0d after=%0d fields=%0d hits=1",pred,succ,before_store,after_store,fields);fence_cases++;
        end
    // All fm encodings are treated conservatively as FENCE, as required for
    // base implementations. This includes fm=8 (TSO) and reserved nonzero fm.
    for(int fm=1;fm<16;fm++)begin
      setup(); predecessor(5);execute({4'(fm),8'hff,5'd0,3'd0,5'd0,7'h0f},pc+4,0,0);predecessor(4);
      $display("CPU01_CELL matrix=fm fm=%0d hits=1",fm);fence_cases++;
    end
    $display("CPU01_CONTRACT_PASS zero=%0d illegal_cells=%0d illegal_trials=%0d fences=%0d compared=%0d data=%0d",zero_cells,illegal_cells,illegal_trials,fence_cases,compared,data_requests);
    $finish;
  end
  initial begin #1000000000; $fatal(1,"CONTRACT_TIMEOUT"); end
endmodule
