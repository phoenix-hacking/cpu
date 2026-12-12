`timescale 1ns/1ps
// Independent combinational decode audit. Express groups as sets of physical
// registers and widths as byte counts, independently of the DUT's exponents.
module cpu16_geometry_tb #(parameter int VLEN=256);
  import cpu16_pkg::*;
  logic [31:0] insn;
  logic [63:0] a, b, current_type, next_type;
  logic [15:0] vl, next_vl, capacity;
  decoded_t result;
  int configs, cases_checked, accepted, alignments;
  cpu16_decode #(.VLEN(VLEN)) dut(
    .insn_i(insn),.rs1_i(a),.rs2_i(b),.vtype_i(current_type),.vl_i(vl),.vstart_i('0),
    .dec_o(result),.next_type_o(next_type),.next_vl_o(next_vl),.vlmax_o(capacity)
  );

  function automatic int units(input int g);
    case (g)
      0: return 8;
      1: return 16;
      2: return 32;
      3: return 64;
      5: return 1;
      6: return 2;
      7: return 4;
      default: return 0;
    endcase
  endfunction
  function automatic int elements(logic [63:0] t);
    int scale, bytes_per_element;
    scale=units(int'(t[2:0]));
    bytes_per_element=1<<t[5:3];
    if (t>=256 || bytes_per_element>8 || bytes_per_element>scale) return 0;
    return VLEN*scale/(64*bytes_per_element);
  endfunction

  task automatic config_case(logic [31:0] raw, logic [63:0] avl, typ, bit keep=0);
    int n;
    logic [63:0] expected;
    n=elements(typ);
    expected=n==0 ? 64'h8000_0000_0000_0000 : typ;
    insn=raw;
    a=avl;
    b=typ;
    #1;
    if (keep && (n==0 || n!=elements(current_type))) begin
      if (result.op!=INVALID) $fatal(1,"CPU16_KEEP_VL type=%h",typ);
    end else if (result.op!=CONFIGURE || next_type!=expected ||
                 next_vl!=(avl<64'(n) ? avl[15:0] : 16'(n)))
      $fatal(1,"CPU16_CONFIG_CASE raw=%x type=%x avl=%d vl=%d",raw,typ,avl,next_vl);
    configs++;
  endtask

  function automatic logic [63:0] registers(int first, count);
    return ((64'd1<<count)-1)<<first;
  endfunction

  initial begin
    current_type=0;
    vl=3;
    // All immediate type patterns and AVL settings, plus high reserved
    // bits supplied by a scalar register. Compare every keep-vl type pair.
    for (int t=0;t<2048;t++) begin
      int n;
      logic [63:0] lengths[6];
      n=elements(64'(t));
      lengths='{0,1,n>0 ? 64'(n)-1 : 0,64'(n),64'(n+1),64'(2*n)};
      foreach(lengths[i]) begin
        config_case({1'b0,11'(t),5'd1,3'd7,5'd2,7'h57},lengths[i],64'(t));
        config_case(32'h8030_f157,lengths[i],64'(t)); // vsetvl x2,x1,x3
      end
      config_case({1'b0,11'(t),5'd0,3'd7,5'd2,7'h57},'1,64'(t));
      if (t<1024) for (int k=0;k<32;k++)
        config_case({2'b11,10'(t),5'(k),3'd7,5'd2,7'h57},64'(k),64'(t));
    end
    for (int k=11;k<64;k++) config_case(32'h8030_f157,2,64'd1<<k);
    for (int old=0;old<256;old++) begin
      current_type = elements(64'(old))==0 ? 64'h8000_0000_0000_0000 : 64'(old);
      vl=elements(current_type)==0 ? 0 : 1;
      for (int t=0;t<256;t++) begin
        config_case({1'b0,11'(t),5'd0,3'd7,5'd0,7'h57},64'(vl),64'(t),1);
        config_case(32'h8030_7057,64'(vl),64'(t),1);
      end
    end

    // Keep a six-bit hit vector for every SEW/LMUL encoding, including
    // reserved types. For a type with no VLMAX use the m1/e8 boundary
    // as a nondegenerate stimulus and require vill at every AVL.
    for (int t=0;t<64;t++) begin
      logic [5:0] seen, rejected;
      logic [63:0] length, lengths[6];
      seen=0;
      rejected=0;
      length=64'(elements(64'(t)));
      if (length==0) length=64'(VLEN/8);
      lengths='{0,1,length-1,length,length+1,2*length};
      foreach (lengths[i]) begin
        config_case({1'b0,11'(t),5'd1,3'd7,5'd0,7'h57},lengths[i],64'(t));
        config_case(32'h8030_f057,lengths[i],64'(t));
        seen[i]=1;
        config_case(32'h8030_f157,lengths[i],64'(t)|64'h100);
        rejected[i]=next_type[63] && next_vl==0;
      end
      if (!(&seen && &rejected)) $fatal(1,"CPU16_AVL_CROSS");
      $display("CPU16_AVL_CELL vlen=%0d vsew=%0d vlmul=%0d avl=%b reserved=%b",VLEN,t/8,t%8,seen,rejected);
      config_case(32'h8030_7157,'1,64'(t));
    end

    // Finite ordinary memory space. Test all vd/vs3 and vs2 encodings on
    // indexed accesses. Neither unit nor scalar stride consumes vector vs2.
    for (int g=0;g<8;g++) for (int e=0;e<4;e++) begin
      int sew, n;
      sew=1<<e;
      current_type=64'(8*e+g);
      n=elements(current_type);
      if (n==0) continue;
      vl=16'(n);
      for (int d=0;d<32;d++) for (int x=0;x<32;x++) for (int y=0;y<32;y++) begin
        int span;
        bit ok;
        span=(n*sew+VLEN/8-1)/(VLEN/8);
        ok=d%span==0 && x%span==0 && y%span==0;
        insn={6'd0,1'b1,5'(y),5'(x),3'd0,5'(d),7'h57};
        #1;
        if (result.op!==(ok ? ADD : INVALID)) $fatal(1,"CPU16_GROUP_ALIGN %x",insn);
        alignments++;
      end
      for (int w=0;w<4;w++) for (int mode=0;mode<4;mode++)
      for (int fields=1;fields<=8;fields++) begin
        int enc, data, reg_count, index_count;
        bit indexed, valid_shape;
        enc=1<<w;
        indexed=mode%2==1;
        data=indexed ? sew : enc;
        reg_count=(data*n+VLEN/8-1)/(VLEN/8);
        index_count=(enc*n+VLEN/8-1)/(VLEN/8);
        valid_shape=enc*n>=VLEN/64 && enc*n<=VLEN && fields*reg_count<=8;
        for (int vm=0;vm<=1;vm++) for (int wr=0;wr<=1;wr++)
        for (int d=0;d<32;d++) for (int j=0;j<(indexed ? 32 : 1);j++) begin
          logic [63:0] data_regs, indices;
          bit ok;
          data_regs=registers(d,fields*reg_count);
          indices=indexed ? registers(j,index_count) : 0;
          ok=valid_shape && d%reg_count==0 && (data_regs>>32)==0;
          if (indexed && j%index_count!=0) ok=0;
          if (vm==0 && (data_regs[0] || indices[0])) ok=0;
          if (|(data_regs & indices)) begin
            if (wr==1) ok=ok && data==enc;
            else if (fields!=1) ok=0;
            else if (data<enc) ok=ok && d==j;
            else if (data>enc) ok=ok && enc*n>=VLEN/8 &&
              indices==(data_regs & ~registers(d,reg_count-index_count));
          end
          insn={3'(fields-1),1'b0,2'(mode),1'(vm),5'(j),5'd1,
                3'(w==0 ? 0 : w+4),5'(d),wr==1 ? 7'h27 : 7'h07};
          #1;
          if (result.op!==(ok ? (wr==1 ? STORE : LOAD) : INVALID) || capacity!=16'(n))
            $fatal(1,"CPU16_GEOMETRY insn=%x vtype=%x expect_legal=%b op=%d",insn,current_type,ok,result.op);
          cases_checked++;
          if (ok) accepted++;
        end
      end
    end
    $display("CPU16_GEOMETRY_PASS vlen=%0d configurations=%0d memory=%0d legal=%0d alignment=%0d",
      VLEN,configs,cases_checked,accepted,alignments);
    $finish;
  end
endmodule
