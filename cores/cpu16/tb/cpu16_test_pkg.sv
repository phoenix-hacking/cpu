`timescale 1ns/1ps
package cpu16_test_pkg;
  import cpu16_pkg::*;
  // The stimulus describes intent separately from the instruction bits.
  typedef struct packed {
    command_t cmd;
    logic illegal;
    logic [63:0] expect_type;
    logic [15:0] expect_vl;
    logic [5:0] fault;
    logic [15:0] fault_index;
    logic [2:0] pattern, fault_field;
    logic cancel;
  } step_t;
  typedef struct packed {
    logic reset, accept, request, response, complete, stale, stalled, busy;
    step_t step;
    request_t req;
    response_t rsp;
    completion_t done;
    logic [63:0] vtype;
    logic [15:0] vl, vstart;
  } sample_t;

  class campaign;
    step_t items[$];
    int unsigned vlen, generation, seed;
    logic [63:0] tag;
    int unsigned config_bins, mask_cases, restart_cases;
    function new(int bits, int s);
      vlen = bits;
      seed = s;
      generation = 1;
    endfunction

    function void emit(input logic [31:0] inst, input logic [63:0] a=0, b=0,
                       input bit illegal=0);
      step_t x;
      x = '0;
      tag++;
      x.cmd = '{generation,tag,64'h8000_0000 + tag*4,inst,a,b,3'd0};
      x.illegal = illegal;
      items.push_back(x);
    endfunction

    // Use eighths of a register here. The RTL uses a signed exponent.
    function int eighths(int group);
      case (group)
        0,1,2,3: return 8<<group;
        5,6,7: return 1<<(group-5);
        default: return 0;
      endcase
    endfunction
    function void configure(int sew, int group, int policy, int avl, int kind=0);
      int t, limit;
      logic [31:0] raw;
      logic [63:0] a;
      t = sew*8 + group + policy*64;
      limit = (sew < 4 && eighths(group)>=(1<<sew)) ?
              (vlen*eighths(group))/(64<<sew) : 0;
      a = 64'(avl);
      raw = {1'b0,11'(t),5'd1,3'd7,5'd2,7'h57};
      case (kind)
        1: raw = {2'b11,10'(t),5'(avl),3'd7,5'd2,7'h57};
        2: raw = {7'b1000000,5'd3,5'd1,3'd7,5'd2,7'h57};
        3: begin raw[19:15] = 0; a = 0; avl = limit; end
        4: begin raw[19:15] = 0; raw[11:7] = 0; end
        default: ;
      endcase
      emit(raw,a,64'(t));
      items[$].expect_type = limit == 0 ? (64'd1 << 63) : 64'(t);
      items[$].expect_vl = 16'(avl < limit ? avl : limit);
    endfunction

    function void memory(bit store, int regno, int sew, logic [63:0] base,
                         int pattern=0, bit masked=0, int mode=0, logic [63:0] stride=0,
                         int fault=0, int idx=0, bit cancel=0);
      emit({3'b000,1'b0,2'(mode),!masked,5'(mode==0 ? 0 : 8),5'd1,
            3'(sew==0 ? 0 : sew+4),5'(regno),store ? 7'h27 : 7'h07},base,stride);
      items[$].pattern = 3'(pattern);
      items[$].fault = 6'(fault);
      items[$].fault_index = 16'(idx);
      items[$].cancel = cancel;
      if (cancel) begin generation++; tag=0; end
    endfunction

    function void math_op(int fn, int vd=24, int vs2=16, int vs1=8,
                          int form=0, bit masked=0, logic [63:0] scalar=0, bit illegal=0);
      emit({6'(fn),!masked,5'(vs2),5'(vs1),3'(form),5'(vd),7'h57},scalar,0,illegal);
    endfunction

    function void csr(int addr, int form=2, int src=0, logic [63:0] value=0, bit illegal=0);
      emit({12'(addr),5'(src),3'(form),5'd3,7'h73},value,0,illegal);
    endfunction

    function void xfer(bit store, int regno, int eew, int fields, int mode,
                       logic [63:0] base, logic [63:0] stride=0, bit masked=0,
                       int op=0, int reason=0, int index=0, int field=0,
                       bit illegal=0, int pattern=0, bit cancel=0, int offset_reg=8);
      emit({3'(fields-1),1'b0,2'(mode),!masked,5'(mode==0 ? op : offset_reg),5'd1,
            3'(eew==0 ? 0 : eew+4),5'(regno),store ? 7'h27 : 7'h07},base,stride,illegal);
      items[$].fault = 6'(reason);
      items[$].fault_index = 16'(index);
      items[$].fault_field = 3'(field);
      items[$].pattern = 3'(pattern);
      items[$].cancel = cancel;
      if (cancel) begin generation++; tag=0; end
    endfunction

    function void reductions_and_compress();
      int n;
      for (int e=0;e<4;e++) for (int g=0;g<4;g++) begin
        n=vlen*(1<<g)/(8<<e);
        configure(e,g,0,n);
        memory(0,16,e,'h3000);
        memory(0,8,e,'h4000);
        for (int pattern=1;pattern<=4;pattern++) begin
          configure(0,0,0,vlen/8);
          memory(0,0,0,'h5000,pattern);
          memory(0,7,0,'h6000,pattern);
          configure(e,g,pattern%4,pattern==3 ? n-1 : n);
          for (int fn=0;fn<8;fn++) begin
            math_op(fn,25,16,9,2,1);
            // Use a separate configuration for single-register scalar readback.
            configure(e,0,0,1);
            memory(1,25,e,'h7000);
            configure(e,g,pattern%4,pattern==3 ? n-1 : n);
          end
          math_op(23,24,16,7,2);
          configure(e,g,0,n);
          memory(1,24,e,'h8000);
        end
        math_op(23,16,16,7,2,0,0,1);
        math_op(23,24,16,24,2,0,0,1);
        math_op(23,24,16,16,2,0,0,1);
        math_op(23,24,16,7,2,1,0,1);
        csr('h008,5,1);
        math_op(23,24,16,7,2,0,0,1);
        csr('h008); csr('h008,5,0);
      end
    endfunction

    function void extended_memory();
      int span, units, data_units, n;
      bit bad;
      // Exact fractional boundaries, arithmetic on odd registers, full tails.
      for (int g=5;g<=7;g++) for (int e=0;e<4;e++) begin
        if (eighths(g)<(1<<e)) continue;
        n=vlen*eighths(g)/(64<<e);
        for (int j=0;j<6;j++) begin
          case (j)
            0: span=0;
            1: span=1;
            2: span=n-1;
            3: span=n;
            4: span=n+1;
            default: span=2*n;
          endcase
          configure(e,g,j%4,span);
          config_bins++;
        end
        configure(e,g,0,n);
        memory(0,3,e,'h800);
        math_op(0,5,3,3);
        memory(1,5,e,'h840);
        math_op(15,5,3,1,3);
        memory(1,5,e,'h880);
      end
      // Cover the geometry matrix with non-overlapping aligned groups,
      // including shapes for which vtype is legal but EMUL or NF is not.
      configure(0,0,0,vlen/8);
      memory(0,0,0,'h800,3);
      for (int e=0;e<4;e++) for (int g=0;g<8;g++) begin
        if (eighths(g)<(1<<e)) continue;
        configure(e,g,0,3);
        for (int w=0;w<4;w++) for (int m=0;m<4;m++) begin
          units=eighths(g)*(1<<w)/(1<<e);
          data_units=(m%2==1) ? eighths(g) : units;
          for (int nf=1;nf<=8;nf++) begin
            bad=units<1 || units>64 || data_units*nf>64;
            for (int masked=0;masked<=1;masked++) begin
              xfer(0,16,w,nf,m,'hfff8,-64'd8,masked,0,0,0,0,bad);
              xfer(1,16,w,nf,m,'h4000,0,masked,0,0,0,0,bad);
            end
          end
        end
      end
      // Field faults, replay from field zero, and partial FF segments.
      configure(0,0,0,8);
      memory(0,0,0,'h800,3);
      for (int nf=1;nf<=8;nf++) begin
        for (int f=0;f<nf;f++) begin
          for (int st=0;st<2;st++) begin
            for (int m=0;m<4;m++) begin
              xfer(st,16,0,nf,m,'hffe,8,1,0,13+2*st,3,f);
              xfer(st,16,0,nf,m,'hffe,8,1);
              memory(1,16,0,'h7000);
            end
          end
          xfer(0,16,0,nf,0,'hffe,0,0,16,5,0,f);
          xfer(0,16,0,nf,0,'hffe,0,0,16);
          xfer(0,16,0,nf,0,'hffe,0,1,16,13,1,f); // masked segment zero
          csr('hc20);
          configure(0,0,0,8);
          xfer(1,16,0,nf,0,'h3000);
          xfer(0,16,0,nf,0,'hffe,0,0,16,5,7,f);
          configure(0,0,0,8);
        end
      end
      // Deliberate overlap, alignment and opcode boundaries.
      configure(1,1,0,8);
      xfer(0,30,1,2,0,0,0,0,0,0,0,0,1); // group extends beyond v31
      xfer(0,17,1,2,0,0,0,0,0,0,0,0,1); // field alignment
      xfer(0,16,1,2,1,0,0,0,0,0,0,0,1,0,0,18); // segment overlaps indices
      xfer(0,16,2,1,1,0,0,0,0,0,0,0,1,0,0,10); // index alignment
      xfer(0,10,2,1,1,0,0,0,0,0,0,0,1); // narrowing into high half
      xfer(0,8,2,1,1,0); memory(1,8,1,'h800);
      xfer(0,8,0,1,3,0,0,0,0,0,0,0,1); // widening from low half
      xfer(0,8,0,1,3,0,0,0,0,0,0,0,0,0,0,9); memory(1,8,1,'h800);
      xfer(1,8,0,1,3,0,0,0,0,0,0,0,1); // two source widths
      xfer(1,0,1,1,0,0,0,1,0,0,0,0,1);
      xfer(1,16,1,1,0,0,0,0,16,0,0,0,1);
      xfer(0,16,1,1,0,0,0,0,12,0,0,0,1);
      xfer(0,16,1,1,0,0); items[$].cmd.insn[28]=1; items[$].illegal=1;
      xfer(0,16,1,1,0,0); items[$].cmd.insn[14:12]=3'b100; items[$].illegal=1;
      // Mask, whole-register and CSR forms. Snapshot all 32 registers to
      // persistent backing memory, overwrite them, restore and verify bytes.
      configure(0,1,0,13);
      xfer(0,0,0,1,0,0,0,0,11);
      xfer(1,0,0,1,0,0,0,0,11);
      xfer(0,3,0,2,0,0,0,0,8,0,0,0,1);
      xfer(1,0,1,1,0,0,0,0,8,0,0,0,1);
      xfer(0,0,0,3,0,0,0,0,8,0,0,0,1);
      xfer(0,0,0,1,0,0,0,1,11,0,0,0,1);
      csr('h00f,5,5); csr('h00a); csr('h009); csr('h009,7,1); csr('h00f);
      csr('h008,1,1,'1); csr('h008); csr('hc20,1,0,0,1); csr('h008);
      csr('h008,5,0); csr('hc22); csr('hc21); csr('hc20);
      configure(0,4,0,0); // vill must not block register save/restore
      for (int b=0;b<32;b+=8) begin
        xfer(0,b,0,8,0,'h2000,0,0,8);
        xfer(1,b,0,8,0,'h8000+b*(vlen/8),0,0,8,0,0,0,0,6);
        xfer(0,b,1,8,0,0,0,0,8,0,0,0,0,1);
      end
      for (int b=0;b<32;b+=8) begin
        xfer(0,b,b/8,8,0,'h8000+b*(vlen/8),0,0,8,0,0,0,0,6);
        xfer(1,b,0,8,0,'h9000+b*(vlen/8),0,0,8);
      end
      // Store aliasing and reset after part of a segment is visible.
      configure(0,0,0,8);
      xfer(1,16,0,3,2,'h8100,0,0,0,0,0,0,0,6);
      xfer(0,20,0,3,0,'h8100,0,0,0,0,0,0,0,6);
      xfer(1,20,0,3,0,'h9000);
      for (int st=0;st<2;st++) begin
        xfer(st,16,0,4,0,'h8100,0,0,0,0,2,2,0,6,1);
        configure(0,0,0,8);
        xfer(0,16,0,4,0,'h8100,0,0,0,0,0,0,0,6);
        xfer(1,16,0,4,0,'h8200);
      end
    endfunction

    function void build();
      int lengths[6], n, length, dest;
      int funcs[7];
      funcs = '{0,2,4,6,9,10,11};
      math_op(0,24,16,8,0,0,0,1); // reset vill
      for (int e=0; e<4; e++) for (int g=0; g<4; g++) begin
        n = vlen * (1<<g) / (8<<e);
        lengths = '{0,1,n-1,n,n+1,2*n};
        foreach (lengths[j]) begin
          configure(e,g,j%4,lengths[j]);
          configure(e,g+4,j%4,lengths[j]); // fractional and reserved LMUL
          config_bins += 2;
        end
        configure(e+4,g,0,n);
        configure(e,g,0,n,3);
        configure(e,g,1,n,4);
        if (g!=0) math_op(0,25,16,8,0,0,0,1);
        for (int pattern=1; pattern<=4; pattern++) begin
          // One register of packed v0 bits even for the largest group.
          configure(0,0,0,vlen/8,2);
          memory(0,0,0,'h1000,pattern);
          configure(e,g,0,n);
          memory(0,8,e,'h2000);
          memory(0,16,e,'h3000);
          memory(0,24,e,'h4000);
          for (int policy=0; policy<4; policy++) begin
            for (int j=0; j<4; j++) begin
              length = lengths[j];
              dest = (policy+j)%2 ? 24 : 16;
              configure(e,g,policy,length);
              math_op(funcs[(e+g+pattern+policy+j)%7],dest,16,8,0,1);
              configure(e,g,0,n);
              memory(1,dest,e,'h5000);
              mask_cases++;
            end
          end
        end
        // Permutes, signed immediates, scalar arithmetic and reduction.
        configure(e,g,0,n);
        memory(0,8,e,'h6000,5);
        for (int k=0; k<8; k++) begin
          case (k)
            0: math_op(12);
            1: math_op(14,24,16,3,3,1);
            2: math_op(15,24,16,8,4,0,2);
            3: math_op(0,24,16,31,3);
            4: math_op(0,24,16,8,4,1,'hffff);
            5: math_op(0,24,16,8,2,1);
            6: math_op(12,24,16,8,4,0,'1);
            7: math_op(15,24,16,8,4,0,'1);
          endcase
          memory(1,24,e,'h7000);
        end
        math_op(12,16,16,8,0,0,0,1);
        math_op(14,16,16,3,3,0,0,1);
        math_op(0,0,16,8,0,1,0,1);
        math_op(63,24,16,8,0,0,0,1);
      end
      configure(2,0,0,3,1);
      emit(32'h80007057 | (1<<15) | (2<<20),3,64'h1_0000_0010);
      items[$].expect_type = 64'h8000_0000_0000_0000;
      emit(32'h0000_7057,0,0,1); // keep vl while vill
      configure(2,0,0,3);
      emit(32'h0000_7057,0,0,1); // keep vl with different VLMAX
      for (int e=0; e<4; e++) begin
        configure(e,2,0,8);
        memory(0,8,e,'h9000,5);
        for (int store=0; store<2; store++) begin
          for (int i=0; i<8; i++) begin
            for (int reason=0; reason<3; reason++) begin
              memory(0,16,e,'ha000);
              memory(1'(store),16,e,64'h1000-(64'd4<<e),0,0,0,0,
                     (reason==0 ? 13 : reason==1 ? 5 : 4) + store*2,i);
              if (i!=0) begin
                math_op(0,24,16,8,2,0,0,1);
                emit('1,0,0,1);
              end
              memory(1'(store),16,e,64'h1000-(64'd4<<e));
              memory(1,16,e,'hb000);
              restart_cases++;
            end
          end
        end
        for (int m=1; m<4; m++) begin
          for (int stride=-1; stride<=1; stride++) begin
            memory(0,16,e,'h2000,0,0,m,64'(stride)<<e);
            memory(1,16,e,'h3000,0,0,m,64'(stride)<<e);
          end
        end
        configure(0,0,0,1);
        memory(0,0,0,'h1000,3);
        configure(e,2,0,8);
        memory(0,16,e,'h2000,0,1,0,0,13,0); // disabled element
        memory(1,16,e,'h3000,0,1,0,0,15,2);
        memory(0,16,e,'h2000,0,1,0,0,13,3);
        memory(0,16,e,'h2000,0,1);
        memory(1,16,e,'h4000);
        memory(0,16,e,'h3000,0,0,0,0,0,2,1);
        configure(e,2,0,8);
        memory(0,16,e,'h4000);
        memory(1,16,e,'h5000,0,0,0,0,0,4,1);
        configure(e,2,0,8);
        memory(1,16,e,'h5000);
      end
      reductions_and_compress();
      extended_memory();
    endfunction
  endclass

  class reference;
    byte unsigned bytes[1024];
    int vbytes, width, group_bytes, vl, first, cursor, vcsr;
    int fields, field_no, data_bytes, index_bytes, pitch, length;
    bit fof;
    byte unsigned shadow[4096];
    int unsigned trims, field_rejects, segment_accesses, backing_reads;
    logic [63:0] typ;
    step_t current;
    completion_t expected;
    request_t pending;
    bit live, waiting, mem_op, store, masked;
    int unsigned commands, retired, reads, writes, faults, stale, resets, traps;
    int unsigned stall_cycles, cycles, active_elements;
    logic [63:0] digest;

    function new(int vlen);
      vbytes = vlen/8;
      clear();
    endfunction
    function void clear();
      foreach (bytes[i]) bytes[i] = 0;
      typ = 64'h8000_0000_0000_0000;
      width = 1;
      group_bytes = vbytes;
      vcsr = 0;
      vl = 0;
      first = 0;
      live = 0;
      waiting = 0;
    endfunction
    function logic [63:0] read_v(int regno, int i, int count=0);
      logic [63:0] value;
      value = 0;
      if (!count) count=width;
      for (int b=0; b<count; b++) value[8*b+:8] = bytes[regno*vbytes+i*count+b];
      return value;
    endfunction
    function void write_v(int regno, int i, logic [63:0] value, int count=0);
      if (!count) count=width;
      for (int b=0; b<count; b++) bytes[regno*vbytes+i*count+b] = value[8*b+:8];
    endfunction
    function bit enabled(int i);
      return !masked || bytes[i/8][i%8];
    endfunction
    function void arithmetic();
      int fn, vd, vs2, vs1, form, maximum, target;
      logic [63:0] a,b,value,amount,total;
      fn = current.cmd.insn[31:26];
      vd = current.cmd.insn[11:7];
      vs1 = current.cmd.insn[19:15];
      vs2 = current.cmd.insn[24:20];
      form = current.cmd.insn[14:12];
      maximum = group_bytes/width;
      amount = form == 3 ? vs1 : current.cmd.rs1;
      total = read_v(vs1,0);
      target = 0;
      for (int i=first; i<vl; i++) begin
        if (!enabled(i)) continue;
        active_elements++;
        a = read_v(vs2,i);
        if (form==2) begin
          longint signed src, acc;
          src=$signed(a << (64-width*8));
          acc=$signed(total << (64-width*8));
          case(fn)
            0: total+=a;
            1: total&=a;
            2: total|=a;
            3: total^=a;
            4: if (a<total) total=a;
            5: if (src<acc) total=a;
            6: if (a>total) total=a;
            7: if (src>acc) total=a;
            23: if (bytes[vs1*vbytes+i/8][i%8]) begin
              write_v(vd,target,a);
              target++;
            end
            default: $fatal(1,"CPU16_UNKNOWN_REDUCTION");
          endcase
          continue;
        end
        if (form==0) b = read_v(vs1,i);
        else if (form==3) b = 64'($signed(current.cmd.insn[19:15]));
        else b = current.cmd.rs1;
        if (fn!=12 && width<8) b %= (64'd1 << (width*8));
        if (fn==12 && form==3) b = vs1;
        case (fn)
          0: value = a+b;
          2: value = a-b;
          4: value = a<b ? a : b;
          6: value = a>b ? a : b;
          9: value = a&b;
          10: value = a|b;
          11: value = a^b;
          12: value = b < maximum ? read_v(vs2,int'(b)) : 0;
          14: begin
            if (amount > i) continue;
            value = read_v(vs2,i-int'(amount));
          end
          15: value = amount < (maximum-i) ? read_v(vs2,i+int'(amount)) : 0;
          default: $fatal(1,"CPU16_UNKNOWN_STIMULUS");
        endcase
        write_v(vd,i,value);
      end
      if (form==2 && fn!=23 && vl!=0) write_v(vd,0,total);
    endfunction
    function void skip_masked();
      while (cursor < length && !enabled(cursor)) cursor++;
    endfunction
    function void csr_access(logic [31:0] raw);
      logic [63:0] val, src;
      case(raw[31:20])
        8: val=first;
        9: val=vcsr%2;
        10: val=vcsr/2;
        15: val=vcsr;
        'hc20: val=vl;
        'hc21: val=typ;
        'hc22: val=vbytes;
        default: $fatal(1,"CPU16_UNKNOWN_CSR");
      endcase
      expected.rd=raw[11:7];
      expected.scalar=val;
      src=raw[14] ? raw[19:15] : current.cmd.rs1;
      if (raw[13:12]==1 || raw[19:15]!=0) begin
        case(raw[13:12])
          1: val=src;
          2: val|=src;
          3: val&=~src;
          default: $fatal(1,"CPU16_CSR_FORM");
        endcase
        case(raw[31:20])
          8: first=int'(val) & (8*vbytes-1);
          9: vcsr=(vcsr&6)|val[0];
          10: vcsr=(vcsr&1)|(val[1:0]*2);
          15: vcsr=val[2:0];
          default: $fatal(1,"CPU16_READ_ONLY_CSR");
        endcase
      end
    endfunction

    function void accept(step_t item);
      logic [31:0] raw;
      if (live) $fatal(1,"CPU16_DOUBLE_ADMISSION");
      current = item;
      commands++;
      live = 1;
      raw = item.cmd.insn;
      expected = '{epoch:item.cmd.epoch,tag:item.cmd.tag,pc:item.cmd.pc,default:'0};
      mem_op = 0;
      masked = !raw[25];
      if (item.illegal) begin
        expected.trap = 1;
        expected.cause = 2;
        expected.tval = raw;
        traps++;
      end else if (raw[6:0]==7'h57 && raw[14:12]==7) begin
        typ = item.expect_type;
        vl = item.expect_vl;
        width = 1 << typ[5:3];
        group_bytes = typ[2] ? vbytes/(1<<(8-typ[2:0])) : vbytes*(1<<typ[1:0]);
        expected.rd = raw[11:7];
        expected.scalar = vl;
        first = 0;
      end else if (raw[6:0]==7'h73) begin
        csr_access(raw);
      end else if (raw[6:0]==7'h57) begin
        arithmetic();
        first = 0;
      end else begin
        mem_op = 1;
        store = raw[6:0]==7'h27;
        fields = int'(raw[31:29])+1;
        field_no = 0;
        index_bytes = 1<<raw[13:12];
        data_bytes = raw[26] ? width : index_bytes;
        pitch = (group_bytes*data_bytes/width+vbytes-1)/vbytes;
        length = vl;
        fof = raw[27:20] inside {8'h10,8'h30};
        if (raw[27:26]==0 && raw[24:20]==8) begin
          length = fields*vbytes/data_bytes;
          fields = 1;
        end
        if (raw[27:26]==0 && raw[24:20]==11) length=(vl+7)/8;
        cursor = first;
        skip_masked();
      end
    endfunction

    function void check_request(request_t r);
      logic [63:0] addr;
      logic [31:0] inst;
      if (!live || !mem_op || waiting || cursor>=length) $fatal(1,"CPU16_UNEXPECTED_REQUEST");
      inst = current.cmd.insn;
      addr = current.cmd.rs1;
      case (inst[27:26])
        0: addr += cursor*data_bytes*fields;
        2: addr += current.cmd.rs2 * cursor;
        default: addr += read_v(inst[24:20],cursor,index_bytes);
      endcase
      addr += field_no*data_bytes;
      if (r.id.field != field_no) $fatal(1,"CPU16_SEGMENT_FIELD");
      if (fields>1) segment_accesses++;
      if (r.id.element != cursor || !enabled(cursor)) $fatal(1,"CPU16_ELEMENT_INDEX");
      if (r.id.epoch != current.cmd.epoch || r.id.tag != current.cmd.tag ||
          r.write != store || (1<<r.size) != data_bytes || r.addr != addr)
        $fatal(1,"CPU16_MEMORY_REQUEST tag=%0d idx=%0d",r.id.tag,cursor);
      if (store && r.data !== read_v(inst[11:7]+field_no*pitch,cursor,data_bytes))
        $fatal(1,"CPU16_STORE_DATA tag=%0d idx=%0d expected=%h got=%h",
               r.id.tag,cursor,read_v(inst[11:7]+field_no*pitch,cursor,data_bytes),r.data);
      if (store) writes++; else reads++;
      digest = {digest[58:0],digest[63:59]} ^ r.addr ^ r.data ^ r.id.tag ^ cursor;
      waiting = 1;
      pending = r;
    endfunction

    function void tick(sample_t s);
      bit reject;
      cycles++;
      if (s.reset) begin
        if (live) begin
          if (!current.cancel || !waiting) $fatal(1,"CPU16_RESET_OWNERSHIP");
          resets++;
        end
        clear();
        return;
      end
      if (s.stalled) stall_cycles++;
      if (s.accept) accept(s.step);
      if (s.request) check_request(s.req);
      if (s.response) begin
        reject = !waiting || s.rsp.id != pending.id;
        if (s.stale != reject) $fatal(1,"CPU16_STALE_OWNER");
        if (reject) begin
          stale++;
          if (s.rsp.id.field!=pending.id.field) field_rejects++;
        end
        else begin
          waiting = 0;
          if (s.rsp.fault != (current.fault != 0 && cursor==current.fault_index && field_no==current.fault_field))
            $fatal(1,"CPU16_FAULT_INJECTION");
          if (s.rsp.fault) begin
            if (fof && cursor>0) begin
              vl=cursor;
              trims++;
            end else begin
              first = cursor;
              expected.trap = 1;
              expected.cause = current.fault;
              expected.tval = pending.addr;
              faults++;
            end
            cursor = length;
          end else begin
            if (current.pattern==6) begin
              for (int b=0;b<data_bytes;b++) begin
                int location;
                location=(pending.addr+b)%4096;
                if (store) shadow[location]=pending.data[b*8+:8];
                else if (s.rsp.data[b*8+:8]!==shadow[location]) $fatal(1,"CPU16_BACKING_BYTE");
              end
              if (!store) backing_reads++;
            end
            if (!store) write_v(current.cmd.insn[11:7]+field_no*pitch,cursor,s.rsp.data,data_bytes);
            field_no++;
            if (field_no==fields) begin
              field_no=0;
              cursor++;
              skip_masked();
            end
          end
        end
      end
      if (s.complete) begin
        if (!live || waiting || (mem_op && cursor<length) || current.cancel)
          $fatal(1,"CPU16_EARLY_COMPLETION");
        if (mem_op && !expected.trap) first = 0;
        if (s.done !== expected) $fatal(1,"CPU16_COMPLETION tag=%0d insn=%h expected=%h got=%h",
          current.cmd.tag,current.cmd.insn,expected,s.done);
        if (s.vstart != first) $fatal(1,"CPU16_RESTART_INDEX wanted=%0d got=%0d",first,s.vstart);
        if (s.vtype != typ || s.vl != vl) $fatal(1,"CPU16_CONFIGURATION");
        retired++;
        live = 0;
      end
    endfunction

    function void finish(int count);
      if (commands!=count || live || waiting || retired+resets!=count || faults!=520 ||
          trims!=72 || field_rejects==0 || segment_accesses==0 || backing_reads==0 ||
          resets!=10 || stale<10 || traps==0 || stall_cycles==0 || active_elements==0)
        $fatal(1,"CPU16_UNFINISHED got=%0d want=%0d faults=%0d resets=%0d",commands,count,faults,resets);
      $display("CPU16_CHECKED commands=%0d completions=%0d illegal=%0d faults=%0d resets=%0d trims=%0d segment_requests=%0d wrong_fields=%0d backing_reads=%0d reads=%0d writes=%0d stale=%0d stalls=%0d active=%0d cycles=%0d digest=%016h",
        commands,retired,traps,faults,resets,trims,segment_accesses,field_rejects,backing_reads,reads,writes,stale,stall_cycles,active_elements,cycles,digest);
    endfunction
  endclass
endpackage
