`timescale 1ns/1ps
// Finite CPU1 ISA/EEI products. All state changes use public instructions and
// bus handshakes; internal reads only check the complete architectural GPR bank.
module cpu01_backlog2_tb;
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
    for(int k=0;k<=delay;k++) begin
      ready=k==delay; #1;
      if(!req || instr!=fetch || address!==addr || write!=(mask!=0) ||
         payload!==data || strobes!==mask || consume)
        $fatal(1,"CPU01_B2_BUS pc=%h fetch=%0d address=%h expected=%h",pc,fetch,address,addr);
      @(negedge clk);
      if(retired.valid) $fatal(1,"CPU01_B2_EARLY_RETIRE");
    end
    ready=0;
    for(int k=0;k<=delay;k++) begin
      valid=k==delay; reply=response; error=failed && valid; #1;
      if(req || !consume || retired.valid) $fatal(1,"CPU01_B2_OWNER");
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
      if(req || retired.valid) $fatal(1,"CPU01_B2_EXECUTE");
      @(negedge clk);
    end
    if(!fetch_error && (rmask!=0 || wmask!=0))
      transfer(0,{effective[31:2],2'b0},wdata,32'hf1807fa5,wmask,trap);
    observed=retired;
    if($test$plusargs("CORRUPT_IMMEDIATE") && word[6:0]==7'h17 && !trap) observed.rd_wdata^=1;
    if($test$plusargs("CORRUPT_FAULT") && trap) observed.tval^=4;
    if(observed!==expected)
      $fatal(1,"CPU01_B2_RETIRE word=%h expected=%h observed=%h",word,expected,observed);
    if(!trap) begin order++; if(rd!=0) registers[rd]=value; end
    if(instret!==order || halted!==trap) $fatal(1,"CPU01_B2_COUNT");
    foreach(registers[r]) if(dut.gpr_q[r]!==registers[r]) $fatal(1,"CPU01_B2_GPR r=%0d",r);
    if(trap && (req || trap_pc!==pc || cause!==code || tval!==bad)) $fatal(1,"CPU01_B2_TRAP");
    if(word[6:0]==7'h0f && !trap && (req && !instr || consume)) $fatal(1,"CPU01_B2_FENCE_OWNER");
    pc=expected.next_pc; compared++;
    if(trap) begin
      failed_accesses++;
      repeat(3)begin @(negedge clk);if(req || retired.valid || !halted)$fatal(1,"CPU01_B2_TERMINAL");end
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
  task automatic immediate_matrix;
    logic [31:0] k,w,v,np,base;logic [32:0] sum;int bits,shift,lo,hi,patterns;
    // Five encoding layouts; U is exercised through both LUI and AUIPC.
    for(int fmt=0;fmt<6;fmt++)begin
      bits=(fmt<=1)?12:((fmt==2)?12:20);shift=(fmt==2||fmt==5)?1:((fmt==3||fmt==4)?12:0);
      patterns=4+2*(bits-1);
      for(int signbit=0;signbit<2;signbit++)for(int pat=0;pat<patterns;pat++)for(int boundary=0;boundary<2;boundary++)begin
        if(pat<4) k=((pat&1)!=0?1:0)|((pat&2)!=0?(32'd1<<(bits-2)):0);
        else if((pat-4)<bits-1)k=32'd1<<(pat-4);
        else k=((32'd1<<(bits-1))-1)^(32'd1<<(pat-4-(bits-1)));
        k=(k|(32'(signbit)<<(bits-1)))<<shift;
        restart();setreg(1,32'h20000000);setreg(2,32'h89abcdef);
        base=boundary==0?32'h100:32'hfffffff0;at_pc(base);
        case(fmt)
          0:w=iword(int'(k),1,0,3);
          1:w=swords(k);
          2:w=bwords(k);
          3:w={k[31:12],5'd3,7'h37};
          4:w={k[31:12],5'd3,7'h17};
          default:w=jwords(k);
        endcase
        v=decoded(w,fmt);np=pc+4;sum={1'b0,pc}+{1'b0,v};
        case(fmt)
          0:execute(w,np,3,registers[1]+v);
          1:begin
            lo=int'((registers[1]+v)&3);execute(w,np,0,0,registers[1]+v,0,4'(1<<lo),registers[2]<<(lo*8));
          end
          2,5:begin
            hi=int'((pc+v)&3);
            execute(w,pc+v,fmt==5?3:0,fmt==5?pc+4:0,0,0,0,0,hi!=0,hi!=0?0:0,hi!=0?pc+v:0);
          end
          3:execute(w,np,3,v);
          default:execute(w,np,3,pc+v);
        endcase
        $display("CPU01_B2_CELL matrix=immediate format=%0d sign=%0d pattern=%0d pc_boundary=%0d carry=%0d hits=1",fmt,signbit,pat,boundary,sum[32]);matrix_cells++;
      end
    end
  endtask
  task automatic fault_matrix;
    logic [31:0] bases[4],pcs[4],addr,w,code;int f3,width,lanes;
    bases='{'h100,'hffc,'h7ffffffc,'hfffffffc};pcs='{'h100,'hffc,'h7ffffffc,'hfffffffc};
    for(int kind=0;kind<6;kind++)for(int width_id=0;width_id<((kind==0||kind==5)?1:3);width_id++)
    for(int boundary=0;boundary<4;boundary++)for(int offset=0;offset<4;offset++)begin
      // Data byte misalignment is unreachable; half/word bad alignments are
      // exact, while access errors only address legal lanes.
      width=(kind==0||kind==5)?4:(1<<width_id);
      if(kind==0 && offset!=0)continue;
      if(kind==5 && offset!=2)continue;
      if(kind<=2 && kind!=0 && offset%width!=0)continue;
      if((kind==3||kind==4) && offset%width==0)continue;
      restart();setreg(2,32'hdeadbeef);setreg(3,32'ha55a7e81);addr=bases[boundary]+32'(offset);setreg(1,addr);at_pc(pcs[boundary]);
      if(kind==0)execute(32'h12300193,pc,0,0,0,0,0,0,1,1,pc,1);
      else if(kind==5)execute(jwords(2),pc,0,0,0,0,0,0,1,0,pc+2);
      else begin
        f3=width_id;w=(kind==2||kind==4)?swords(0,f3):iword(0,1,f3,3,3);
        code=(kind==1)?5:((kind==2)?7:((kind==3)?4:6));
        if(kind<=2) execute(w,pc,0,0,addr,kind==1?4'(((1<<width)-1)<<offset):0,kind==2?4'(((1<<width)-1)<<offset):0,kind==2?registers[2]<<(offset*8):0,1,code,addr);
        else execute(w,pc,0,0,0,0,0,0,1,code,addr);
      end
      $display("CPU01_B2_CELL matrix=fault kind=%0d width=%0d boundary=%0d offset=%0d hits=1",kind,width,boundary,offset);matrix_cells++;
    end
  endtask
  initial begin
    void'($value$plusargs("DELAY=%d",delay));
    immediate_matrix();fault_matrix();
    $display("CPU01_B2_PASS cells=%0d compared=%0d data=%0d faults=%0d delay=%0d",matrix_cells,compared,data_requests,failed_accesses,delay);$finish;
  end
  initial begin #1000000000;$fatal(1,"CPU01_B2_TIMEOUT");end
endmodule
