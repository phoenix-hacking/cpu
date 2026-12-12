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
    logic [2:0] pattern;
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
      x.cmd = '{generation,tag,64'h8000_0000 + tag*4,inst,a,b};
      x.illegal = illegal;
      items.push_back(x);
    endfunction

    function void configure(int sew, int group, int policy, int avl, int kind=0);
      int t, limit;
      logic [31:0] raw;
      logic [63:0] a;
      t = sew*8 + group + policy*64;
      limit = (sew < 4 && group < 4) ? (vlen/(8<<sew))*(1<<group) : 0;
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
    endfunction
  endclass

  class reference;
    byte unsigned bytes[1024];
    int vbytes, width, grouping, vl, first, cursor;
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
      grouping = 1;
      vl = 0;
      first = 0;
      live = 0;
      waiting = 0;
    endfunction
    function logic [63:0] read_v(int regno, int i);
      logic [63:0] value;
      value = 0;
      for (int b=0; b<width; b++) value[8*b+:8] = bytes[regno*vbytes+i*width+b];
      return value;
    endfunction
    function void write_v(int regno, int i, logic [63:0] value);
      for (int b=0; b<width; b++) bytes[regno*vbytes+i*width+b] = value[8*b+:8];
    endfunction
    function bit enabled(int i);
      return !masked || bytes[i/8][i%8];
    endfunction
    function void arithmetic();
      int fn, vd, vs2, vs1, form, maximum;
      logic [63:0] a,b,value,amount,total;
      fn = current.cmd.insn[31:26];
      vd = current.cmd.insn[11:7];
      vs1 = current.cmd.insn[19:15];
      vs2 = current.cmd.insn[24:20];
      form = current.cmd.insn[14:12];
      maximum = grouping*vbytes/width;
      amount = form == 3 ? vs1 : current.cmd.rs1;
      total = read_v(vs1,0);
      for (int i=first; i<vl; i++) begin
        if (!enabled(i)) continue;
        active_elements++;
        a = read_v(vs2,i);
        if (form==2) begin total += a; continue; end
        if (form==0) b = read_v(vs1,i);
        else if (form==3) b = 64'($signed(current.cmd.insn[19:15]));
        else b = current.cmd.rs1;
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
      if (form==2 && vl!=0) write_v(vd,0,total);
    endfunction
    function void skip_masked();
      while (cursor < vl && !enabled(cursor)) cursor++;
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
        grouping = 1 << typ[2:0];
        expected.rd = raw[11:7];
        expected.scalar = vl;
        first = 0;
      end else if (raw[6:0]==7'h57) begin
        arithmetic();
        first = 0;
      end else begin
        mem_op = 1;
        store = raw[6:0]==7'h27;
        cursor = first;
        skip_masked();
      end
    endfunction

    function void check_request(request_t r);
      logic [63:0] addr;
      logic [31:0] inst;
      if (!live || !mem_op || waiting || cursor>=vl) $fatal(1,"CPU16_UNEXPECTED_REQUEST");
      inst = current.cmd.insn;
      addr = current.cmd.rs1;
      case (inst[27:26])
        0: addr += cursor*width;
        2: addr += current.cmd.rs2 * cursor;
        default: addr += read_v(inst[24:20],cursor);
      endcase
      if (r.id.element != cursor || !enabled(cursor)) $fatal(1,"CPU16_ELEMENT_INDEX");
      if (r.id.epoch != current.cmd.epoch || r.id.tag != current.cmd.tag ||
          r.write != store || (1<<r.size) != width || r.addr != addr)
        $fatal(1,"CPU16_MEMORY_REQUEST tag=%0d idx=%0d",r.id.tag,cursor);
      if (store && r.data !== read_v(inst[11:7],cursor))
        $fatal(1,"CPU16_STORE_DATA tag=%0d idx=%0d expected=%h got=%h",
               r.id.tag,cursor,read_v(inst[11:7],cursor),r.data);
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
        if (reject) stale++;
        else begin
          waiting = 0;
          if (s.rsp.fault != (current.fault != 0 && cursor==current.fault_index))
            $fatal(1,"CPU16_FAULT_INJECTION");
          if (s.rsp.fault) begin
            first = cursor;
            expected.trap = 1;
            expected.cause = current.fault;
            expected.tval = pending.addr;
            faults++;
            cursor = vl;
          end else begin
            if (!store) write_v(current.cmd.insn[11:7],cursor,s.rsp.data);
            cursor++;
            skip_masked();
          end
        end
      end
      if (s.complete) begin
        if (!live || waiting || (mem_op && cursor<vl) || current.cancel)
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
      if (commands!=count || live || waiting || retired+resets!=count || faults!=196 ||
          resets!=8 || stale<8 || traps==0 || stall_cycles==0 || active_elements==0)
        $fatal(1,"CPU16_UNFINISHED got=%0d want=%0d faults=%0d resets=%0d",commands,count,faults,resets);
      $display("CPU16_CHECKED commands=%0d completions=%0d illegal=%0d faults=%0d resets=%0d reads=%0d writes=%0d stale=%0d stalls=%0d active=%0d cycles=%0d digest=%016h",
        commands,retired,traps,faults,resets,reads,writes,stale,stall_cycles,active_elements,cycles,digest);
    endfunction
  endclass
endpackage
