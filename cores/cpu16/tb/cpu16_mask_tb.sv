`timescale 1ns/1ps
// Fix VLMAX at eight by changing LMUL with SEW and VLEN. This lets an
// identical program cross every tail length on two different geometries.
module cpu16_mask_tb #(parameter int VLEN=256, LANES=4, WRITE_BANKS=1);
  import cpu16_pkg::*;
  import cpu16_fp_reference::*;
  localparam int INTEGER_FN[7]='{0,2,4,6,9,10,11};
  localparam int FLOAT_FN[12]='{0,2,36,39,40,41,42,43,44,45,46,47};
  bit clk, rst_n, offer, ready, done_valid, req_valid, rsp_valid, rsp_ready, stale;
  always #5 clk=~clk;
  command_t cmd;
  completion_t done;
  request_t req;
  response_t rsp;
  logic [63:0] vtype;
  logic [15:0] vl, vstart;
  cpu16_core #(.VLEN(VLEN),.LANES(LANES),.WRITE_BANKS(WRITE_BANKS)) dut (
    .clk_i(clk),.rst_ni(rst_n),.cmd_valid_i(offer),.cmd_ready_o(ready),.cmd_i(cmd),
    .done_valid_o(done_valid),.done_ready_i(1'b1),.done_o(done),
    .req_valid_o(req_valid),.req_ready_i(1'b1),.req_o(req),
    .rsp_valid_i(rsp_valid),.rsp_ready_o(rsp_ready),.rsp_i(rsp),
    .stale_o(stale),.vtype_o(vtype),.vl_o(vl),.vstart_o(vstart)
  );
  word_t values[4][8], observed[8], expected[8];
  int requests, checked, seed;
  word_t state, digest;
  logic [143:0] hits;

  function automatic word_t sample_word();
    state ^= state << 13;
    state ^= state >> 7;
    state ^= state << 17;
    return state;
  endfunction

  // A request's base selects the source array. Check element identity,
  // direction and byte addressing before supplying the next-cycle reply.
  always @(posedge clk) begin
    rsp_valid <= req_valid;
    if (req_valid) begin
      if (req.id.tag!=cmd.tag || req.id.epoch!=1 || req.id.field!=0 ||
          req.id.element!=requests || requests>=8 || req.write!=(cmd.insn[6:0]==7'h27) ||
          req.addr!=cmd.rs1+(64'(requests)<<req.size)) $fatal(1,"CPU16_MASK_TRANSFER");
      rsp <= '{id:req.id,data:values[cmd.rs1[9:8]][requests],default:'0};
      if (req.write) observed[requests] <= req.data;
      requests <= requests+1;
    end
    if (offer && ready) requests <= 0;
    if (rsp_valid && (!rsp_ready || stale)) $fatal(1,"CPU16_MASK_REPLY");
  end

  function automatic word_t integer_value(input int fn, input word_t a,b);
    case(fn)
      0: return a+b;
      2: return a-b;
      4: return a<b ? a : b;
      6: return a>b ? a : b;
      9: return a&b;
      10: return a|b;
      11: return a^b;
      default: $fatal(1,"CPU16_MASK_OP");
    endcase
  endfunction

  task automatic group(int sew, fn, form, overlap);
    int bytes, vd, vs1, lmul, count, fmt, slot;
    logic [7:0] mask;
    logic [4:0] flags;
    word_t scalar, limit, left, right, old_value;
    cpu05_fp_pkg::result_t fp;
    bit floating, vector_rhs;
    bytes=1<<sew;
    limit='1 >> (64-bytes*8);
    floating=form==1 || form==5;
    vector_rhs=form==0 || form==1;
    lmul=(sew-(VLEN==128 ? 1 : 2))&7;
    vd=overlap==0 ? 16 : overlap==2 ? 12 : 8;
    vs1=vector_rhs ? (overlap==3 ? 8 : 12) : 29;
    hits=0;
    for (int pattern=0;pattern<4;pattern++) for (int policy=0;policy<4;policy++)
      for (int length=0;length<=8;length++) begin
        slot=36*pattern+9*policy+length;
        case (pattern)
          0: mask='1;
          1: mask=0;
          2: mask=8'haa;
          default: begin
            mask=8'(sample_word());
            if (mask inside {0,8'hff,8'haa}) mask^=8'h24;
          end
        endcase
        values[0][0]=64'(mask);
        scalar=sample_word();
        if (floating) scalar=boxed(scalar,sew==3);
        flags=0;
        for (int i=0;i<8;i++) begin
          for (int r=1;r<=3;r++) values[r][i]=sample_word()&limit;
          left=values[1][i];
          right=vector_rhs ? values[vs1==8 ? 1 : 2][i] : scalar;
          if (form==3) right=-64'd3; // 5-bit immediate 29
          old_value=values[vd==8 ? 1 : vd==12 ? 2 : 3][i];
          expected[i]=old_value;
          if (i<length && mask[i]) begin
            if (floating) begin
              fp=cpu16_fp_reference::reference(fn,sew==3,0,left,boxed(right,sew==3),old_value);
              flags |= fp.flags;
              expected[i]=fp.value;
            end else expected[i]=integer_value(fn,left,right&limit)&limit;
          end
        end
        fmt=(policy<<6)|(sew<<3)|lmul;
        for (int step=0;step<9;step++) begin
          cmd.tag++;
          cmd.pc=cmd.tag*4;
          cmd.rs1=0;
          count=0;
          case (step)
            0,5,7: cmd.insn={2'b11,10'(fmt),5'(step==5 ? length : 8),3'd7,5'd1,7'h57};
            1: begin
              cmd.insn={7'd1,5'd11,5'd1,3'd0,5'd0,7'h07};
              count=1;
            end
            2,3,4,8: begin
              cmd.rs1=step==8 ? 0 : 64'(step-1)<<8;
              cmd.insn={7'd1,5'd0,5'd1,3'(sew==0 ? 0 : sew+4),
                        5'(step==8 ? vd : 4*step),step==8 ? 7'h27 : 7'h07};
              count=8;
            end
            default: begin
              cmd.rs1=scalar;
              cmd.insn={6'(fn),1'b0,5'd8,5'(vs1),3'(form),5'(vd),7'h57};
            end
          endcase
          if (!ready) $fatal(1,"CPU16_MASK_READY");
          offer=1;
          @(negedge clk);
          offer=0;
          while (!done_valid) @(negedge clk);
          if (done.trap || done.tag!=cmd.tag || done.epoch!=1 || done.pc!=cmd.pc ||
              requests!=count || vstart!=0 || vtype!=fmt || vl!=(step==5 || step==6 ? length : 8) ||
              done.fflags!==(step==6 ? flags : 0))
            $fatal(1,"CPU16_MASK_CONTEXT insn=%h step=%0d count=%0d vl=%0d",cmd.insn,step,requests,vl);
          @(negedge clk);
        end
        for (int i=0;i<8;i++) begin
          // The documented policy chooses undisturbed even if agnostic
          // writes would be legal. Check that deterministic commitment.
          if (observed[i]!==expected[i])
            $fatal(1,"CPU16_MASK_VALUE sew=%0d fn=%0d form=%0d overlap=%0d mask=%h vl=%0d policy=%0d i=%0d got=%h want=%h",
                   bytes*8,fn,form,overlap,mask,length,policy,i,observed[i],expected[i]);
          digest=(digest^observed[i])*64'h100000001b3;
        end
        digest=(digest^64'(flags))*64'h100000001b3;
        hits[slot]=1;
        checked++;
      end
    if (!(&hits)) $fatal(1,"CPU16_MASK_CROSS");
    $display("CPU16_MASK_CELL sew=%0d fn=%0d form=%0d overlap=%0d hits=%036h",bytes*8,fn,form,overlap,hits);
  endtask

  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=42;
    state=64'hd1b54a32d192ed03 ^ 64'(seed);
    digest=64'hcbf29ce484222325;
    cmd='0;
    cmd.epoch=1;
    repeat (4) @(negedge clk);
    rst_n=1;
    @(negedge clk);
    for (int sew=0;sew<4;sew++) for (int form=0;form<=5;form++) begin
      if (form==2 || ((form==1 || form==5) && sew<2)) continue;
      for (int op=0;op<((form==1 || form==5) ? 12 : 7);op++) begin
        int fn;
        fn=(form==1 || form==5) ? FLOAT_FN[op] : INTEGER_FN[op];
        if ((form==3 && fn inside {2,4,6}) || (form==1 && fn==39)) continue;
        for (int overlap=0;overlap<((form==0 || form==1) ? 4 : 2);overlap++)
          group(sew,fn,form,overlap);
      end
    end
    if (checked!=48384) $fatal(1,"CPU16_MASK_TOTAL");
    $display("CPU16_MASK_PASS vlen=%0d lanes=%0d banks=%0d seed=%0d checks=%0d digest=%016h",
             VLEN,LANES,WRITE_BANKS,seed,checked,digest);
    $finish;
  end
  initial begin
    repeat (6000000) @(posedge clk);
    $fatal(1,"CPU16_MASK_TIMEOUT");
  end
endmodule
