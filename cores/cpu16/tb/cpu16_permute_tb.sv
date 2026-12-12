`timescale 1ns/1ps
// Fix VLMAX at eight by changing LMUL with SEW and VLEN. This lets an
// identical program cross every tail length on two different geometries.
module cpu16_permute_tb #(parameter int VLEN=256, LANES=4, WRITE_BANKS=1);
  import cpu16_pkg::*;
  typedef logic [63:0] word_t;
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
  int requests, checked, seed, illegal;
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
          req.id.element!=16'(requests) || requests>=8 || req.write!=(cmd.insn[6:0]==7'h27) ||
          req.addr!=cmd.rs1+(64'(requests)<<req.size)) $fatal(1,"CPU16_PERMUTE_TRANSFER");
      rsp <= '{id:req.id,data:values[cmd.rs1[9:8]][requests],default:'0};
      if (req.write) observed[requests] <= req.data;
      requests <= requests+1;
    end
    if (offer && ready) requests <= 0;
    if (rsp_valid && (!rsp_ready || stale)) $fatal(1,"CPU16_PERMUTE_REPLY");
  end

  // Narrow signed operands by shifting their sign bit to the top before
  // comparison. Arithmetic is performed at full width, then truncated.
  function automatic word_t fold(int fn, bits, word_t acc, value);
    logic signed [63:0] lhs,rhs;
    lhs=$signed(acc<<(64-bits));
    rhs=$signed(value<<(64-bits));
    case (fn)
      0: return (acc+value) & ('1>>(64-bits));
      1: return acc & value;
      2: return acc | value;
      3: return acc ^ value;
      4: return acc<value ? acc : value;
      5: return lhs<rhs ? acc : value;
      6: return acc>value ? acc : value;
      7: return lhs>rhs ? acc : value;
      default: $fatal(1,"CPU16_PERMUTE_FOLD");
    endcase
  endfunction

  task automatic issue(int count, length, fmt, bit trap=0);
    cmd.tag++;
    cmd.pc=64'(cmd.tag)*4;
    if (!ready) $fatal(1,"CPU16_PERMUTE_READY");
    offer=1;
    @(negedge clk);
    offer=0;
    while (!done_valid) @(negedge clk);
    if (done.trap!=trap || done.tag!=cmd.tag || done.epoch!=1 || done.pc!=cmd.pc ||
        requests!=count || vstart!=0 || vtype!=64'(fmt) || vl!=16'(length) || done.fflags!=0 ||
        (trap && (done.cause!=2 || done.tval!=64'(cmd.insn))))
      $fatal(1,"CPU16_PERMUTE_CONTEXT insn=%h trap=%b wanted=%b count=%0d vl=%0d",cmd.insn,done.trap,trap,requests,vl);
    @(negedge clk);
  endtask
  task automatic configure(int length, fmt);
    cmd.insn={2'b11,10'(fmt),5'(length),3'd7,5'd1,7'h57};
    issue(0,length,fmt);
  endtask
  task automatic group(int sew, fn, form, overlap);
    int fmt, bits, vd, vs1, count, source, distance;
    bit trap, vm;
    logic [7:0] mask;
    logic [2:0] width;
    word_t limit, accumulator, offset;
    bits=8<<sew;
    width=3'(sew==0 ? 0 : sew+4);
    limit='1>>(64-bits);
    fmt=(sew<<3)|((sew-(VLEN==128 ? 1 : 2))&7);
    vd=overlap==0 ? 16 : overlap==1 ? 8 : 12;
    trap=overlap!=0 && (fn inside {12,14,23});
    hits=0;
    for (int pattern=0;pattern<4;pattern++) for (int variant=0;variant<4;variant++)
      for (int length=0;length<=8;length++) begin
        case (pattern)
          0: mask='1;
          1: mask=0;
          2: mask=8'haa;
          default: mask=8'(sample_word())|8'h11;
        endcase
        case (variant)
          0: distance=0;
          1: distance=1;
          2: distance=5;
          default: distance=31;
        endcase
        offset=(variant==3 && form==4) ? 64'h8000_0000_0000_0001 : 64'(distance);
        vm=fn==23 || pattern==0;
        vs1=form==3 ? distance : form==4 ? 7 : 12;
        values[0][0]=64'(mask);
        for (int i=0;i<8;i++) begin
          for (int j=1;j<=3;j++) values[j][i]=sample_word()&limit;
          if (fn==12 && form==0) begin
            case (variant)
              0: values[2][i]=64'(7-i);
              1: values[2][i]=(64'(i)+5)%8;
              2: values[2][i]=i[0] ? 7 : 8;
              default: values[2][i]&=15;
            endcase
          end
          if (fn==23 && i==0) values[2][0][7:0]=mask;
          expected[i]=values[vd==8 ? 1 : vd==12 ? 2 : 3][i];
        end
        count=0;
        accumulator=values[2][0];
        if (!trap) begin
          for (int i=0;i<length;i++) if (mask[i]) begin
            if (fn<8) accumulator=fold(fn,bits,accumulator,values[1][i]);
            else if (fn==23) begin
              expected[count]=values[1][i];
              count++;
            end else begin
              if (fn==12 && form==0) source=int'(values[2][i]);
              else if (fn==14 && offset>64'(i)) continue;
              else if (offset>=8) source=8;
              else if (fn==14) source=i-distance;
              else if (fn==15) source=i+distance;
              else source=distance;
              // Slide-down and gather can read beyond vl up to VLMAX.
              expected[i]=source>=8 ? 0 : values[1][source];
            end
          end
          if (fn<8 && length!=0) expected[0]=accumulator;
        end
        configure(8,fmt);
        cmd.rs1=0;
        cmd.insn={7'd1,5'd11,5'd1,3'd0,5'd0,7'h07};
        issue(1,8,fmt);
        for (int j=1;j<=3;j++) begin
          cmd.rs1=64'(j)<<8;
          cmd.insn={7'd1,5'd0,5'd1,width,5'(4*j+4),7'h07};
          issue(8,8,fmt);
        end
        configure(length,fmt);
        cmd.rs1=offset;
        cmd.insn={6'(fn),vm,5'd8,5'(vs1),3'(form),5'(vd),7'h57};
        issue(0,length,fmt,trap);
        configure(8,fmt);
        cmd.rs1=0;
        cmd.insn={7'd1,5'd0,5'd1,width,5'(vd),7'h27};
        issue(8,8,fmt);
        for (int i=0;i<8;i++) begin
          if (observed[i]!==expected[i])
            $fatal(1,"CPU16_PERMUTE_VALUE sew=%0d fn=%0d form=%0d alias=%0d mask=%h vl=%0d variant=%0d index=%0d got=%h want=%h",
                   bits,fn,form,overlap,mask,length,variant,i,observed[i],expected[i]);
          digest=(digest^observed[i])*64'h100000001b3;
        end
        hits[36*pattern+9*variant+length]=1;
        checked++;
        if (trap) illegal++;
      end
    if (!(&hits)) $fatal(1,"CPU16_PERMUTE_CROSS");
    $display("CPU16_PERMUTE_CELL sew=%0d fn=%0d form=%0d overlap=%0d hits=%036h",bits,fn,form,overlap,hits);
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
    for (int sew=0;sew<4;sew++) begin
      for (int fn=0;fn<8;fn++) for (int a=0;a<3;a++) group(sew,fn,2,a);
      for (int a=0;a<3;a++) begin
        group(sew,23,2,a);
        group(sew,12,0,a);
      end
      for (int form=3;form<=4;form++) for (int a=0;a<2;a++) begin
        group(sew,12,form,a);
        group(sew,14,form,a);
        group(sew,15,form,a);
      end
    end
    if (checked!=24192 || illegal!=4608) $fatal(1,"CPU16_PERMUTE_TOTAL");
    $display("CPU16_PERMUTE_PASS vlen=%0d lanes=%0d banks=%0d seed=%0d checks=%0d illegal=%0d digest=%016h",
             VLEN,LANES,WRITE_BANKS,seed,checked,illegal,digest);
    $finish;
  end
  initial begin
    repeat (4000000) @(posedge clk);
    $fatal(1,"CPU16_PERMUTE_TIMEOUT");
  end
endmodule
