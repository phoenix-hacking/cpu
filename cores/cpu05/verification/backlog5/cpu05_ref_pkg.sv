`timescale 1ns/1ps
// Architectural oracle: independent instruction decode and byte memory.
// It never invokes RTL execution, translation, CSR, cache or FP helpers.
package cpu05_ref_pkg;
`ifdef CPU_STANDALONE
  localparam string FP_VECTOR_DIR = "verification/vectors/fp/";
`else
  localparam string FP_VECTOR_DIR = "cores/cpu05/verification/vectors/fp/";
`endif
  import cpu05_pkg::*;
  function automatic bit [31:0] ref_i(input int imm, r1, f, d);
    return ((32'(imm)&4095)<<20) | (32'(r1)<<15) | (32'(f)<<12) |
           (32'(d)<<7) | 32'h13;
  endfunction
  function automatic bit [31:0] ref_r(input int f7, r2, r1, f, d);
    return (32'(f7)<<25) | (32'(r2)<<20) | (32'(r1)<<15) |
           (32'(f)<<12) | (32'(d)<<7) | 32'h33;
  endfunction
  function automatic bit [31:0] ref_load(input int imm, r1, d);
    return (ref_i(imm,r1,2,d)&32'hffffff80) | 32'h03;
  endfunction
  function automatic bit [31:0] ref_store(input int imm, r2, r1);
    return ((32'(imm)&32'hfe0)<<20) | (32'(r2)<<20) | (32'(r1)<<15) |
           (2<<12) | ((32'(imm)&31)<<7) | 32'h23;
  endfunction
  function automatic bit [31:0] ref_jump(input int imm, d);
    bit [31:0] k;
    k=32'(imm);
    return ((k&32'h100000)<<11) | ((k&32'h7fe)<<20) |
           ((k&32'h800)<<9) | (k&32'hff000) | (32'(d)<<7) | 32'h6f;
  endfunction
  function automatic bit [31:0] ref_branch(input int imm, r1, f);
    bit [31:0] k;
    k=32'(imm);
    return ((k&32'h1000)<<19) | ((k&32'h7e0)<<20) |
           (32'(r1)<<15) | (32'(f)<<12) | ((k&30)<<7) |
           ((k&32'h800)>>4) | 32'h63;
  endfunction

  function automatic bit [31:0] expand_rv32c(input bit [15:0] c,
      output bit legal, output int family);
    int rd, r1p, r2, r2p, immediate, displacement;
    bit [31:0] result;
    rd=int'(c[11:7]); r1p=8+int'(c[9:7]);
    r2=int'(c[6:2]); r2p=8+int'(c[4:2]);
    immediate=-int'(c[12])*32+int'(c[6:2]);
    displacement=-int'(c[12])*2048+int'(c[8])*1024+
                 int'(c[10:9])*256+int'(c[6])*128+int'(c[7])*64+
                 int'(c[2])*32+int'(c[11])*16+int'(c[5:3])*2;
    legal=1; family=-1; result=32'h00000013;
    case (c[1:0])
      0: case(c[15:13])
        0: begin // C.ADDI4SPN, zero offset is reserved.
          immediate=int'(c[10:7])*64+int'(c[12:11])*16+
                    int'(c[5])*8+int'(c[6])*4;
          family=0; legal=immediate!=0; result=ref_i(immediate,2,0,r2p);
        end
        2: begin
          immediate=int'(c[5])*64+int'(c[12:10])*8+int'(c[6])*4;
          family=1; result=ref_load(immediate,r1p,r2p);
        end
        6: begin
          immediate=int'(c[5])*64+int'(c[12:10])*8+int'(c[6])*4;
          family=2; result=ref_store(immediate,r2p,r1p);
        end
        default: legal=0; // Floating-point and reserved quadrants.
      endcase
      1: case(c[15:13])
        0: begin family=3; result=ref_i(immediate,rd,0,rd); end
        1: begin family=4; result=ref_jump(displacement,1); end
        2: begin family=5; result=ref_i(immediate,0,0,rd); end
        3: begin
          if(rd==2) begin
            family=6;
            immediate=-int'(c[12])*512+int'(c[4:3])*128+
                      int'(c[5])*64+int'(c[2])*32+int'(c[6])*16;
            legal=immediate!=0; result=ref_i(immediate,2,0,2);
          end else begin
            family=7; legal=immediate!=0;
            result=(32'(immediate)<<12)|(32'(rd)<<7)|32'h37;
          end
        end
        4: case(c[11:10])
          0: begin
            family=8; legal=!c[12]; result=ref_i(int'(c[6:2]),r1p,5,r1p);
          end
          1: begin
            family=9; legal=!c[12]; result=ref_i(1024+int'(c[6:2]),r1p,5,r1p);
          end
          2: begin family=10; result=ref_i(immediate,r1p,7,r1p); end
          3: begin
            legal=!c[12];
            case(c[6:5])
              0: begin family=11; result=ref_r(32,r2p,r1p,0,r1p); end
              1: begin family=12; result=ref_r(0,r2p,r1p,4,r1p); end
              2: begin family=13; result=ref_r(0,r2p,r1p,6,r1p); end
              3: begin family=14; result=ref_r(0,r2p,r1p,7,r1p); end
            endcase
          end
        endcase
        5: begin family=15; result=ref_jump(displacement,0); end
        6,7: begin
          immediate=-int'(c[12])*256+int'(c[6:5])*64+
                    int'(c[2])*32+int'(c[11:10])*8+int'(c[4:3])*2;
          family=c[13]  ?  17 : 16;
          result=ref_branch(immediate,r1p,int'(c[13]));
        end
      endcase
      2: case(c[15:13])
        0: begin family=18; legal=!c[12]; result=ref_i(int'(c[6:2]),rd,1,rd); end
        2: begin
          immediate=int'(c[3:2])*64+int'(c[12])*32+int'(c[6:4])*4;
          family=19; legal=rd!=0; result=ref_load(immediate,2,rd);
        end
        4: begin
          if(!c[12] && r2==0) begin
            family=20; legal=rd!=0; result=(32'(rd)<<15)|32'h67;
          end else if(!c[12]) begin
            family=21; result=ref_r(0,r2,0,0,rd);
          end else if(r2==0 && rd==0) begin
            family=22; result=32'h00100073;
          end else if(r2==0) begin
            family=23; result=(32'(rd)<<15)|32'h000000e7;
          end else begin
            family=24; result=ref_r(0,r2,rd,0,rd);
          end
        end
        6: begin
          immediate=int'(c[8:7])*64+int'(c[12:9])*4;
          family=25; result=ref_store(immediate,r2,2);
        end
        default: legal=0;
      endcase
      default: legal=0;
    endcase
    return result;
  endfunction

  function automatic bit [31:0] expand64(input bit[15:0] c,output bit legal);
    bit[31:0] i;
    int family,rd,r1,r2,imm,q,f3;
    i=expand_rv32c(c,legal,family);
    rd=int'(c[11:7]);r1=8+int'(c[9:7]);r2=8+int'(c[4:2]);
    q=int'(c[1:0]);f3=int'(c[15:13]);imm=0;
    if(q==0 && (f3==1 || f3==3 || f3==5 || f3==7))begin
      imm=int'(c[6:5])*64+int'(c[12:10])*8;legal=1;
      if(f3<4)i=(ref_i(imm,r1,3,r2)&32'hffffff80)|(f3==1 ? 32'h07:32'h03);
      else i=((32'(imm)&32'hfe0)<<20)|(32'(r2)<<20)|(32'(r1)<<15)|(3<<12)|((32'(imm)&31)<<7)|(f3==5 ? 32'h27:32'h23);
    end
    if(q==1 && f3==1)begin
      imm=-int'(c[12])*32+int'(c[6:2]);legal=(rd!=0);
      i=(ref_i(imm,rd,0,rd)&32'hffffff80)|32'h1b;
    end
    if(q==1 && f3==4 && c[11:10]<2)begin
      imm=int'(c[12])*32+int'(c[6:2])+(c[10] ? 1024:0);
      legal=1;i=ref_i(imm,r1,5,r1);
    end
    if(q==1 && f3==4 && c[11:10]==3 && c[12])begin
      legal=c[6:5]<2;
      i=(ref_r(c[5] ? 0:32,r2,r1,0,r1)&32'hffffff80)|32'h3b;
    end
    if(q==2 && f3==0)begin legal=1;i=ref_i(int'(c[12])*32+int'(c[6:2]),rd,1,rd);end
    if(q==2 && (f3==1 || f3==3))begin
      imm=int'(c[4:2])*64+int'(c[12])*32+int'(c[6:5])*8;
      legal=(f3==1 || rd!=0);
      i=(ref_i(imm,2,3,rd)&32'hffffff80)|(f3==1 ? 32'h07:32'h03);
    end
    if(q==2 && (f3==5 || f3==7))begin
      imm=int'(c[9:7])*64+int'(c[12:10])*8;legal=1;r2=int'(c[6:2]);
      i=((32'(imm)&32'hfe0)<<20)|(32'(r2)<<20)|(2<<15)|(3<<12)|((32'(imm)&31)<<7)|(f3==5 ? 32'h27:32'h23);
    end
    return i;
  endfunction

  /* verilator lint_off DECLFILENAME */
  class rv64_memory;
    byte unsigned bytes[longint unsigned];
    bit errors[longint unsigned];
    function bit[7:0] get8(input bit[63:0] address);
      return bytes.exists(address) ? bytes[address]:8'b0;
    endfunction
    function bit[63:0] read(input bit[63:0] address,input int size=8);
      bit[63:0] v;v=0;
      for(int n=0;n<size;n++)v[n*8+:8]=get8(address+64'(n));
      return v;
    endfunction
    function void write(input bit[63:0] address,value,input int size=8);
      for(int n=0;n<size;n++)bytes[address+64'(n)]=value[n*8+:8];
    endfunction
    function void masked_write(input bit[63:0] address,value,input bit[7:0] mask);
      for(int n=0;n<8;n++)if(mask[n])bytes[(address&~64'd7)+64'(n)]=value[n*8+:8];
    endfunction
    function bit fault(input bit[63:0] address,input int size=8);
      for(int n=0;n<size;n++)if(errors.exists(address+64'(n)) && errors[address+64'(n)])return 1;
      return address[63:56]!=0;
    endfunction
  endclass

  typedef struct packed {bit[63:0] value;bit[4:0] flags;bit integer_result,illegal;} golden_fp_t;
  class fp_vectors;
    golden_fp_t cases_by_key[string];
    int cases_loaded;
    function string key(input bit[31:0] i,input bit[63:0] av,bv,cv,iv,input bit[2:0] frm);
      bit[31:0] control;
      bit[2:0] rm;
      bit[63:0] a,b,c,x;
      int group_id;
      a=av;b=bv;c=cv;x=iv;rm=i[14:12]==7 ? frm:i[14:12];group_id=int'(i[31:27]);
      if(i[6:0]!=7'h53)begin control=(i&32'h0600007f)|(32'(rm)<<12);x=0;end
      else begin
        control=(i&32'hfe00007f)|(32'(rm)<<12);c=0;x=0;
        if(group_id==8 || group_id==11 || group_id==24 || group_id==26 || group_id==28 || group_id==30)begin
          control|=i&32'h01f00000;b=0;
        end
        if(group_id==26 || group_id==30)begin a=0;x=iv;end
      end
      return $sformatf("%08h/%016h/%016h/%016h/%016h",control,a,b,c,x);
    endfunction
    function new();
      int list_fd,fd,n;
      string name,line,k;
      bit[31:0] i;
      bit[63:0] a,b,c,x;
      bit[2:0] rm;
      bit[63:0] expected_value;
      bit[4:0] expected_flags;
      bit expected_integer,expected_illegal;
      golden_fp_t value;
      cases_loaded=0;
      list_fd=$fopen({FP_VECTOR_DIR,"index.txt"},"r");
      if(list_fd==0)$fatal(1,"Missing independent FP golden corpus");
      while($fscanf(list_fd,"%s",name)==1)begin
        fd=$fopen({FP_VECTOR_DIR,name},"r");
        if(fd==0)$fatal(1,"Missing FP golden file %s",name);
        while($fgets(line,fd)!=0)begin
          n=$sscanf(line,"%h %h %h %h %h %h %h %h %h %h",i,a,b,c,x,rm,expected_value,expected_flags,expected_integer,expected_illegal);
          if(n!=10)$fatal(1,"Malformed FP golden file");
          value.value=expected_value;value.flags=expected_flags;
          value.integer_result=expected_integer;value.illegal=expected_illegal;
          k=key(i,a,b,c,x,rm);
          if(cases_by_key.exists(k) && cases_by_key[k]!=value)$fatal(1,"Conflicting FP golden key");
          cases_by_key[k]=value;cases_loaded++;
        end
        $fclose(fd);
      end
      $fclose(list_fd);
      if(cases_loaded!=17856)$fatal(1,"Incomplete FP corpus");
    endfunction
    function golden_fp_t lookup(input bit[31:0] i,input bit[63:0] a,b,c,x,input bit[2:0] frm);
      // The independently implemented SV arithmetic accepts every operand.
      // The retained historical corpus constructor is additional provenance;
      // no cases_by_key value participates in this lookup.
      return golden_fp_t'(cpu05_fp_reference_pkg::reference(i,a,b,c,x,frm));
    endfunction
  endclass

  class rv64_model;
    bit[63:0] x[32],f[32],pc,order,hart_id;
    csr_state_t state;
    rv64_memory memory;
    fp_vectors fp;
    bit[63:0] sampled_time,sampled_cycle,sampled_instret,previous_cycle;
    bit[63:0] interval_time_min,interval_time_max;
    bit time_interval_valid;
    bit[11:0] irqs;
    bit bus_result_valid,bus_sc_success;
    bit[63:0] bus_result;
    bit reservation_valid;
    bit[63:0] reservation_address,reservation_byte_address;
    int unsigned reservation_bytes;
    int unsigned integer_events,word_events,m_events,c_events,fp_events,atomic_events,
      load_events,store_events,csr_events,trap_events,interrupt_events,translation_events;
    function new(input rv64_memory mem=null,input fp_vectors vectors=null);
      if(mem==null)memory=new();else memory=mem;fp=vectors;
      reset(0,0);
    endfunction
    function void reset(input bit[63:0] reset_pc=0,id=0);
      foreach(x[n])x[n]=0;foreach(f[n])f[n]=0;
      pc=reset_pc;hart_id=id;order=0;state='0;state.privilege=3;
      state.mstatus=64'ha00000000;
      sampled_time=0;sampled_cycle=0;sampled_instret=0;previous_cycle=0;irqs=0;
      interval_time_min=0;interval_time_max=0;time_interval_valid=0;
      bus_result_valid=0;bus_sc_success=0;bus_result=0;reservation_valid=0;reservation_address=0;
      reservation_byte_address=0;reservation_bytes=0;
      integer_events=0;word_events=0;m_events=0;c_events=0;fp_events=0;atomic_events=0;
      load_events=0;store_events=0;csr_events=0;trap_events=0;interrupt_events=0;translation_events=0;
    endfunction
    function void tick(input bit[63:0] time_value,input bit[11:0] irq_value=0);
      sampled_time=time_value;sampled_cycle=state.mcycle;sampled_instret=state.minstret;irqs=irq_value;
      if(!time_interval_valid)begin interval_time_min=time_value;interval_time_max=time_value;time_interval_valid=1;end
      else begin
        if(time_value<interval_time_min)interval_time_min=time_value;
        if(time_value>interval_time_max)interval_time_max=time_value;
      end
      if(!state.mcountinhibit[0])state.mcycle++;
    endfunction
    function bit[63:0] pending_bits();return (state.mip|{52'b0,irqs})&64'haaa;endfunction
    function bit pmp(input bit[63:0] address,input int size,input bit write_access,execute_access,input bit[1:0] mode);
      bit[63:0] low,high,span,pattern,last;
      bit permitted;
      int ones;
      last=address+64'(size);
      if(address[63:56]!=0 || last<address)return 0;
      for(int n=0;n<16;n++)begin
        low=0;high=0;pattern={10'b0,state.pmpaddr[n]};
        case(state.pmpcfg[n][4:3])
          1:begin low=n==0 ? 0:({10'b0,state.pmpaddr[n-1]}<<2);high=pattern<<2;end
          2:begin low=pattern<<2;high=low+4;end
          3:begin
            ones=0;while(ones<54 && pattern[ones])ones++;
            span=64'd1<<(ones+3);low=(pattern<<2)&~(span-1);high=low+span;
          end
          default:;
        endcase
        if(low<high && address<high && last>low)begin
          permitted=(mode==3&&!state.pmpcfg[n][7]) ||
            (execute_access ? state.pmpcfg[n][2]:(write_access ? state.pmpcfg[n][1]:state.pmpcfg[n][0]));
          return address>=low && last<=high && permitted;
        end
      end
      return mode==3;
    endfunction
    function bit[63:0] translate(input bit[63:0] va,input int size,input bit wr,ex,
                                 output bit faulted,output bit[63:0] cause);
      bit[1:0] mode;
      bit[63:0] address,pte,physical,mask;
      bit permission;
      mode=state.privilege;
      if(!ex && mode==3 && state.mstatus[17])mode=state.mstatus[12:11];
      faulted=0;cause=0;physical=va;
      if(mode!=3 && state.satp[63:60]==8)begin
        translation_events++;
        cause=ex ? 12:(wr ? 15:13);faulted=1;
        if(va[63:39]!={25{va[38]}})return 0;
        address={8'b0,state.satp[43:0],12'b0};
        for(int level=2;level>=0;level--)begin
          address+=((va>>(12+9*level))&511)*8;
          if(!pmp(address,8,0,0,1)||memory.fault(address,8))begin cause=ex ? 1:(wr ? 7:5);return 0;end
          pte=memory.read(address,8);
          if(!pte[0] || (pte[2]&&!pte[1]) || pte[63:54]!=0)return 0;
          if(pte[1]||pte[3])begin
            mask=(64'd1<<(12+9*level))-1;
            if((({8'b0,pte[53:10],12'b0})&mask)!=0)return 0;
            permission=ex ? pte[3]:(wr ? pte[2]:(pte[1]||(state.mstatus[19]&&pte[3])));
            if(mode==0)permission&=pte[4];
            else if(pte[4])permission&=!ex&&state.mstatus[18];
            permission&=pte[6]&&(!wr||pte[7]);
            if(!permission)return 0;
            physical=({8'b0,pte[53:10],12'b0}&~mask)|(va&mask);
            faulted=0;break;
          end
          if(level==0 || pte[4] || pte[6] || pte[7])return 0;
          address={8'b0,pte[53:10],12'b0};
        end
      end
      if(!faulted && (!pmp(physical,size,wr,ex,mode)||memory.fault(physical,size)))begin
        faulted=1;cause=ex ? 1:(wr ? 7:5);
      end
      return physical;
    endfunction
    function bit[63:0] csr_read(input bit[11:0] number,input bit write_requested,output bit legal);
      bit[63:0] v,sstatus_mask;
      int entry;
      v=0;legal=1;entry=0;sstatus_mask=64'h80000003000de122;
      case(number)
        12'h001:v={59'b0,state.fcsr[4:0]};12'h002:v={61'b0,state.fcsr[7:5]};12'h003:v={56'b0,state.fcsr};
        12'h100:v=state.mstatus&sstatus_mask;
        12'h104:v=state.mie&state.mideleg;12'h105:v=state.stvec;12'h106:v=state.scounteren;
        12'h140:v=state.sscratch;12'h141:v=state.sepc;12'h142:v=state.scause;12'h143:v=state.stval;
        12'h144:v=pending_bits()&state.mideleg;12'h180:v=state.satp;
        12'h300:v=state.mstatus;12'h301:v=64'h800000000014112d;
        12'h302:v=state.medeleg;12'h303:v=state.mideleg;12'h304:v=state.mie;12'h305:v=state.mtvec;
        12'h306:v=state.mcounteren;12'h320:v=state.mcountinhibit;
        12'h340:v=state.mscratch;12'h341:v=state.mepc;12'h342:v=state.mcause;12'h343:v=state.mtval;
        12'h344:v=pending_bits();
        12'h3a0,12'h3a2:for(int n=0;n<8;n++)v[n*8+:8]=state.pmpcfg[n+(number==12'h3a2 ? 8:0)];
        12'hb00,12'hc00:v=sampled_cycle;12'hb02,12'hc02:v=sampled_instret;12'hc01:v=sampled_time;
        12'hf11,12'hf12,12'hf13:v=0;12'hf14:v=hart_id;
        default:begin
          if(number>=12'h3b0 && number<12'h3c0)begin entry=int'(number)-944;v={10'b0,state.pmpaddr[entry]};end
          else legal=0;
        end
      endcase
      if(state.privilege<number[9:8] || (write_requested && number[11:10]==3))legal=0;
      if(number>=1 && number<=3 && state.mstatus[14:13]==0)legal=0;
      if(number==12'h180 && state.privilege==1 && state.mstatus[20])legal=0;
      if(number>=12'hc00 && number<=12'hc02 && state.privilege!=3)begin
        if(!state.mcounteren[int'(number[1:0])])legal=0;
        if(state.privilege==0 && !state.scounteren[int'(number[1:0])])legal=0;
      end
      return v;
    endfunction
    function void csr_write(input bit[11:0] number,input bit[63:0] v);
      bit[63:0] status_mask,supervisor_mask;
      int entry;
      status_mask=0;
      status_mask[1]=1;status_mask[3]=1;status_mask[5]=1;status_mask[7]=1;
      status_mask[8]=1;status_mask[12:11]=3;status_mask[14:13]=3;
      status_mask[22:17]='1;
      supervisor_mask=64'h80000003000de122;
      case(number)
        12'h001:begin state.fcsr[4:0]=v[4:0];state.mstatus[14:13]=3;end
        12'h002:begin state.fcsr[7:5]=v[2:0];state.mstatus[14:13]=3;end
        12'h003:begin state.fcsr=v[7:0];state.mstatus[14:13]=3;end
        12'h100:state.mstatus=(state.mstatus&~supervisor_mask)|(v&supervisor_mask&status_mask);
        12'h104:state.mie=(state.mie&~state.mideleg)|(v&state.mideleg&64'haaa);
        12'h105:state.stvec=(v&~64'd3)|(v[1:0]==1 ? 64'd1:64'd0);
        12'h106:state.scounteren=v&7;
        12'h140:state.sscratch=v;12'h141:state.sepc=v&~64'd1;12'h142:state.scause=v;12'h143:state.stval=v;
        12'h144:begin
          // Only delegated, writable supervisor pending bits are aliases.
          bit[63:0] writable;
          writable=state.mideleg&64'd2;
          state.mip=(state.mip&~writable)|(v&writable);
        end
        12'h180:if(v[63:60]==0 || v[63:60]==8)state.satp=v;
        12'h300:begin state.mstatus=v&status_mask;if(v[12:11]==2)state.mstatus[12:11]=0;end
        12'h302:state.medeleg=v&64'hb3ff;12'h303:state.mideleg=v&64'h222;
        12'h304:state.mie=v&64'haaa;
        12'h305:state.mtvec=(v&~64'd3)|(v[1:0]==1 ? 64'd1:64'd0);
        12'h306:state.mcounteren=v&7;12'h320:state.mcountinhibit=v&5;
        12'h340:state.mscratch=v;12'h341:state.mepc=v&~64'd1;12'h342:state.mcause=v;12'h343:state.mtval=v;
        12'h344:state.mip=v&64'h222;
        12'h3a0,12'h3a2:for(int n=0;n<8;n++)begin
          entry=n+(number==12'h3a2 ? 8:0);
          if(!state.pmpcfg[entry][7])begin state.pmpcfg[entry]=v[n*8+:8]&8'h9f;if(!v[n*8])state.pmpcfg[entry][1]=0;end
        end
        12'hb00:state.mcycle=v;12'hb02:state.minstret=v;
        default:if(number>=12'h3b0 && number<12'h3c0)begin
          entry=int'(number)-944;
          if(!state.pmpcfg[entry][7] && (entry==15 || !(state.pmpcfg[entry+1][7]&&state.pmpcfg[entry+1][4:3]==1)))state.pmpaddr[entry]=v[53:0];
        end
      endcase
      state.mstatus|=64'ha00000000;
      state.mstatus[63]=(state.mstatus[14:13]==3);
    endfunction
    function bit eligible_interrupt(output bit[63:0] cause);
      int source_id,best_rank,rank_value;
      bit enabled,found;
      bit[63:0] pending;
      pending=pending_bits()&state.mie;cause=0;found=0;best_rank=100;
      for(int rank=0;rank<6;rank++)begin
        case(rank)0:source_id=11;1:source_id=3;2:source_id=7;3:source_id=9;4:source_id=1;default:source_id=5;endcase
        if(state.mideleg[source_id])enabled=(state.privilege==0)||(state.privilege==1&&state.mstatus[1]);
        else enabled=(state.privilege<3)||state.mstatus[3];
        // Choose by target privilege first, then by the listed source rank.
        rank_value=rank+(state.mideleg[source_id]?6:0);
        if(pending[source_id] && enabled && rank_value<best_rank)begin
          found=1;cause=64'(source_id);best_rank=rank_value;
        end
      end
      return found;
    endfunction
    function retire_t trap_entry(input retire_t incoming);
      retire_t e;
      bit delegated;
      e=incoming;delegated=state.privilege!=3 && e.cause[62:0]<64 &&
        (e.interrupt_taken ? state.mideleg[e.cause[5:0]]:state.medeleg[e.cause[5:0]]);
      e.rd_write=0;e.rd=0;e.rd_data=0;e.fp_write=0;e.fd=0;e.fd_data=0;e.fflags=0;
      e.mem_write=0;e.mem_mask=0;
      if(delegated)begin
        state.sepc=e.pc&~64'd1;state.scause=e.cause;state.stval=e.tval;
        state.mstatus[8]=(state.privilege==1);state.mstatus[5]=state.mstatus[1];state.mstatus[1]=0;
        state.privilege=1;e.next_pc=state.stvec&~64'd3;
        if(e.interrupt_taken && state.stvec[1:0]==1)e.next_pc+=e.cause[62:0]*4;
      end else begin
        state.mepc=e.pc&~64'd1;state.mcause=e.cause;state.mtval=e.tval;
        state.mstatus[12:11]=state.privilege;state.mstatus[7]=state.mstatus[3];state.mstatus[3]=0;
        state.privilege=3;e.next_pc=state.mtvec&~64'd3;
        if(e.interrupt_taken && state.mtvec[1:0]==1)e.next_pc+=e.cause[62:0]*4;
      end
      reservation_valid=0;pc=e.next_pc;order++;trap_events++;
      if(e.interrupt_taken)interrupt_events++;
      return e;
    endfunction
    function golden_fp_t simple_fp(input bit[31:0] i,input bit[63:0] av,bv,iv,output bit handled);
      golden_fp_t r;
      bit d,sa,sb,na,nb,sna,snb,za,zb,ia,suba,lt;
      bit[63:0] a,b,nan_value;
      int group_id;
      r='0;d=i[25];group_id=int'(i[31:27]);handled=1;
      nan_value=d ? 64'h7ff8000000000000:64'hffffffff7fc00000;
      a=(!d&&av[63:32]!=32'hffffffff) ? nan_value:av;
      b=(!d&&bv[63:32]!=32'hffffffff) ? nan_value:bv;
      sa=d ? a[63]:a[31];sb=d ? b[63]:b[31];
      na=d ? (&a[62:52]&&a[51:0]!=0):(&a[30:23]&&a[22:0]!=0);
      nb=d ? (&b[62:52]&&b[51:0]!=0):(&b[30:23]&&b[22:0]!=0);
      sna=na&&!(d ? a[51]:a[22]);snb=nb&&!(d ? b[51]:b[22]);
      za=d ? a[62:0]==0:a[30:0]==0;zb=d ? b[62:0]==0:b[30:0]==0;
      ia=d ? (&a[62:52]&&a[51:0]==0):(&a[30:23]&&a[22:0]==0);
      suba=d ? (a[62:52]==0&&!za):(a[30:23]==0&&!za);
      lt=(za&&zb) ? 0:(sa!=sb ? sa:(sa ? a>b:a<b));
      case(group_id)
        4:begin
          case(i[14:12])0:sa=sb;1:sa=!sb;2:sa=sa^sb;default:r.illegal=1;endcase
          r.value=d ? {sa,a[62:0]}:{32'hffffffff,sa,a[30:0]};
        end
        5:begin
          r.illegal=i[14:12]>1;r.flags[4]=sna||snb;
          if(na&&nb)r.value=nan_value;else if(na)r.value=b;else if(nb)r.value=a;
          else if(za&&zb)begin sa=i[12] ? (sa&&sb):(sa||sb);r.value=d ? {sa,63'b0}:{32'hffffffff,sa,31'b0};end
          else r.value=(lt^i[12]) ? a:b;
        end
        20:begin
          r.integer_result=1;r.illegal=i[14:12]>2;
          if(na||nb)r.flags[4]=i[14:12]!=2||sna||snb;
          else case(i[14:12])0:r.value=64'(lt||a==b||(za&&zb));1:r.value=64'(lt);2:r.value=64'(a==b||(za&&zb));default:;endcase
        end
        28:begin
          r.integer_result=1;r.illegal=i[24:20]!=0||i[14:12]>1;
          if(i[14:12]==0)r.value=d ? av:{{32{av[31]}},av[31:0]};
          else if(na)r.value=sna ? 256:512;
          else if(ia)r.value=sa ? 1:128;
          else if(za)r.value=sa ? 8:16;
          else if(suba)r.value=sa ? 4:32;
          else r.value=sa ? 2:64;
        end
        30:begin r.illegal=i[24:20]!=0||i[14:12]!=0;r.value=d ? iv:{32'hffffffff,iv[31:0]};end
        default:handled=0;
      endcase
      if(i[26])r.illegal=1;
      return r;
    endfunction
    function retire_t step(input retire_t observed);
      retire_t e;
      bit[31:0] raw,i;
      bit[63:0] a,b,v,imm,next_pc,va,pa,pa2,data,old,new_value,cause;
      bit[127:0] product;
      bit legal,rd_write,fd_write,load_op,store_op,atomic_op,fp_memory,
        faulted,branch_taken,write_csr,handled,dirty_fp,inhibit;
      int rd,rs1,rs2,funct3,funct7,size,lane,op,amo;
      golden_fp_t fr;
      e='0;e.valid=1;e.pc=pc;e.next_pc=pc;e.order=order;e.privilege=state.privilege;
      inhibit=state.mcountinhibit[2];
      if(observed.interrupt_taken)begin
        if(!eligible_interrupt(cause))$fatal(1,"Reference observed an ineligible interrupt");
        e.trap=1;e.interrupt_taken=1;e.cause=cause|64'h8000000000000000;
        return trap_entry(e);
      end
      if(pc[0])begin e.trap=1;e.cause=0;e.tval=pc;return trap_entry(e);end
      pa=translate(pc,2,0,1,faulted,cause);
      if(faulted)begin e.trap=1;e.cause=cause;e.tval=pc;return trap_entry(e);end
      raw=32'(memory.read(pa,2));
      e.length=raw[1:0]==3 ? 4:2;
      if(e.length==4)begin
        pa2=translate(pc+2,2,0,1,faulted,cause);
        if(faulted)begin e.length=0;e.trap=1;e.cause=cause;e.tval=pc+2;return trap_entry(e);end
        raw[31:16]=16'(memory.read(pa2,2));
      end
      e.insn=raw;legal=1;i=raw;
      if(e.length==2)begin i=expand64(raw[15:0],legal);c_events++;end
      if(!legal)begin e.trap=1;e.cause=2;e.tval={32'b0,raw};return trap_entry(e);end
      rd=int'(i[11:7]);rs1=int'(i[19:15]);rs2=int'(i[24:20]);
      funct3=int'(i[14:12]);funct7=int'(i[31:25]);op=int'(i[6:0]);
      a=x[rs1];b=x[rs2];v=0;imm=64'($signed(i)>>>20);
      next_pc=pc+64'(e.length);va=0;pa=0;data=0;old=0;new_value=0;size=0;lane=0;amo=0;
      rd_write=0;fd_write=0;load_op=0;store_op=0;atomic_op=0;fp_memory=0;
      branch_taken=0;write_csr=0;handled=0;dirty_fp=0;fr='0;product=0;
      case(op)
        'h37:begin v={{32{i[31]}},i[31:12],12'b0};rd_write=1;end
        'h17:begin v=pc+{{32{i[31]}},i[31:12],12'b0};rd_write=1;end
        'h6f:begin
          imm={{43{i[31]}},i[31],i[19:12],i[20],i[30:21],1'b0};
          next_pc=pc+imm;v=pc+64'(e.length);rd_write=1;
        end
        'h67:begin legal=funct3==0;next_pc=(a+imm)&~64'd1;v=pc+64'(e.length);rd_write=1;end
        'h63:begin
          imm={{51{i[31]}},i[31],i[7],i[30:25],i[11:8],1'b0};
          case(funct3)0:branch_taken=a==b;1:branch_taken=a!=b;4:branch_taken=$signed(a)<$signed(b);
            5:branch_taken=$signed(a)>=$signed(b);6:branch_taken=a<b;7:branch_taken=a>=b;default:legal=0;endcase
          if(branch_taken)next_pc=pc+imm;
        end
        'h13,'h1b:begin
          rd_write=1;
          case(funct3)
            0:v=a+imm;
            2:begin v=64'($signed(a)<$signed(imm));legal=op=='h13;end
            3:begin v=64'(a<imm);legal=op=='h13;end
            4:begin v=a^imm;legal=op=='h13;end
            6:begin v=a|imm;legal=op=='h13;end
            7:begin v=a&imm;legal=op=='h13;end
            1:begin v=a<<(op=='h1b ? {1'b0,i[24:20]}:i[25:20]);legal=op=='h1b ? funct7==0:i[31:26]==0;end
            5:begin
              if(op=='h1b)begin
                if(funct7==0)v={32'b0,a[31:0]>>i[24:20]};
                else if(funct7==32)v=64'($signed(a[31:0])>>>i[24:20]);else legal=0;
              end else begin
                if(i[31:26]==0)v=a>>i[25:20];
                else if(i[31:26]==16)v=$unsigned($signed(a)>>>i[25:20]);else legal=0;
              end
            end
            default:legal=0;
          endcase
          if(op=='h1b)begin v={{32{v[31]}},v[31:0]};word_events++;end
        end
        'h33,'h3b:begin
          rd_write=1;
          if(funct7==1)begin
            m_events++;
            product=128'(a)*128'(b);
            if(op=='h3b)begin
              case(funct3)
                0:v=64'(a[31:0])*64'(b[31:0]);
                4:v=b[31:0]==0 ? 64'hffffffff:(a[31:0]==32'h80000000&&b[31:0]==32'hffffffff ? 64'h80000000:64'($signed(a[31:0])/$signed(b[31:0])));
                5:v=b[31:0]==0 ? 64'hffffffff:64'(a[31:0]/b[31:0]);
                6:v=b[31:0]==0 ? {32'b0,a[31:0]}:(a[31:0]==32'h80000000&&b[31:0]==32'hffffffff ? 64'b0:64'($signed(a[31:0])%$signed(b[31:0])));
                7:v=b[31:0]==0 ? {32'b0,a[31:0]}:64'(a[31:0]%b[31:0]);
                default:legal=0;
              endcase
            end else case(funct3)
              0:v=product[63:0];
              1:v=product[127:64]-(a[63] ? b:64'b0)-(b[63] ? a:64'b0);
              2:v=product[127:64]-(a[63] ? b:64'b0);
              3:v=product[127:64];
              4:v=b==0 ? '1:(a==64'h8000000000000000&&b=='1 ? a:$unsigned($signed(a)/$signed(b)));
              5:v=b==0 ? '1:a/b;
              6:v=b==0 ? a:(a==64'h8000000000000000&&b=='1 ? 64'b0:$unsigned($signed(a)%$signed(b)));
              7:v=b==0 ? a:a%b;
              default:legal=0;
            endcase
          end else begin
            case({i[31:25],i[14:12]})
              10'h000:v=a+b;10'h100:v=a-b;
              10'h001:v=a<<(op=='h3b ? {1'b0,b[4:0]}:b[5:0]);
              10'h002:begin v=64'($signed(a)<$signed(b));legal=op=='h33;end
              10'h003:begin v=64'(a<b);legal=op=='h33;end
              10'h004:begin v=a^b;legal=op=='h33;end
              10'h005:v=op=='h3b ? {32'b0,a[31:0]>>b[4:0]}:a>>b[5:0];
              10'h105:v=op=='h3b ? 64'($signed(a[31:0])>>>b[4:0]):$unsigned($signed(a)>>>b[5:0]);
              10'h006:begin v=a|b;legal=op=='h33;end
              10'h007:begin v=a&b;legal=op=='h33;end
              default:legal=0;
            endcase
          end
          if(op=='h3b)begin v={{32{v[31]}},v[31:0]};word_events++;end
        end
        'h03,'h07:begin
          load_op=1;fp_memory=op=='h07;va=a+imm;size=1<<(funct3&3);
          legal=fp_memory ? (funct3==2||funct3==3):funct3!=7;
          if(fp_memory&&state.mstatus[14:13]==0)legal=0;
          rd_write=!fp_memory;fd_write=fp_memory;
        end
        'h23,'h27:begin
          imm={{52{i[31]}},i[31:25],i[11:7]};va=a+imm;size=1<<funct3;
          store_op=1;fp_memory=op=='h27;legal=fp_memory ? (funct3==2||funct3==3):funct3<=3;
          if(fp_memory)begin b=f[rs2];if(state.mstatus[14:13]==0)legal=0;end
        end
        'h2f:begin
          atomic_events++;atomic_op=1;rd_write=1;size=1<<funct3;va=a;amo=int'(i[31:27]);
          legal=funct3==2||funct3==3;
          case(amo)0,1,4,8,12,16,20,24,28:store_op=1;
            2:begin load_op=1;legal&=rs2==0;end
            3:store_op=1;
            default:legal=0;
          endcase
        end
        'h0f:begin legal=funct3<=1;reservation_valid=0;end
        'h73:begin
          if(funct3!=0)begin
            csr_events++;legal=funct3!=4;
            b=funct3>=4 ? 64'(rs1):a;
            write_csr=(funct3&3)==1 || rs1!=0;
            old=csr_read(i[31:20],write_csr,handled);legal&=handled;rd_write=1;v=old;
            // Counters are nondeterministic within the instruction interval.
            // Constrain that interval before accepting the sampled value.
            if(legal && rd!=0 && (i[31:20]==12'hc00||i[31:20]==12'hb00||i[31:20]==12'hc01))begin
              if(i[31:20]==12'hc01 && (!time_interval_valid||observed.rd_data<interval_time_min||observed.rd_data>interval_time_max+1))
                $fatal(1,"time CSR outside independently sampled instruction interval");
              if(i[31:20]!=12'hc01 && (observed.rd_data<previous_cycle||observed.rd_data>sampled_cycle+1))$fatal(1,"cycle CSR outside instruction interval");
              old=observed.rd_data;v=old;
            end
            case(funct3&3)1:new_value=b;2:new_value=old|b;3:new_value=old&~b;default:legal=0;endcase
            // The externally driven SEIP contributes to the returned value
            // but not to the software bit changed by CSRRS/CSRRC.
            if(i[31:20]==12'h344 && (funct3&3)!=1)begin
              new_value[9]=state.mip[9];
              if(b[9])new_value[9]=(funct3&3)==2;
            end
            if(legal&&write_csr)csr_write(i[31:20],new_value);
            // The declared engine serializes every legal CSR and clears its
            // reservation. This is an implementation-permitted SC failure.
            if(legal)reservation_valid=0;
          end else if(i==32'h00000073)begin e.trap=1;e.cause=64'(8+int'(state.privilege));end
          else if(i==32'h00100073)begin e.trap=1;e.cause=3;e.tval=pc;end
          else if(i==32'h30200073)begin
            legal=state.privilege==3;
            if(legal)begin
              next_pc=state.mepc;state.privilege=state.mstatus[12:11];
              state.mstatus[3]=state.mstatus[7];state.mstatus[7]=1;state.mstatus[12:11]=0;
              if(state.privilege!=3)state.mstatus[17]=0;
              reservation_valid=0;
            end
          end else if(i==32'h10200073)begin
            legal=state.privilege>=1 && !(state.privilege==1&&state.mstatus[22]);
            if(legal)begin
              next_pc=state.sepc;state.privilege=state.mstatus[8] ? 1:0;
              state.mstatus[1]=state.mstatus[5];state.mstatus[5]=1;state.mstatus[8]=0;state.mstatus[17]=0;reservation_valid=0;
            end
          end else if(i==32'h10500073)legal=state.privilege!=0 && !(state.privilege==1&&state.mstatus[21]);
          else if((i&32'hfe007fff)==32'h12000073)begin legal=state.privilege>=1 && !(state.privilege==1&&state.mstatus[20]);reservation_valid=0;end
          else legal=0;
        end
        'h43,'h47,'h4b,'h4f,'h53:begin
          legal=state.mstatus[14:13]!=0;fp_events++;
          if(legal)begin
            if(op=='h53)fr=simple_fp(i,f[rs1],f[rs2],a,handled);else handled=0;
            if(!handled)begin
              if(fp==null)$fatal(1,"FP oracle not configured");
              fr=fp.lookup(i,f[rs1],f[rs2],f[i[31:27]],a,state.fcsr[7:5]);
            end
            legal=!fr.illegal;v=fr.value;rd_write=fr.integer_result;fd_write=!fr.integer_result;
            e.fflags=fr.flags;dirty_fp=1;
          end
        end
        default:legal=0;
      endcase
      if(!legal)begin e.trap=1;e.cause=2;e.tval={32'b0,raw};end
      if(legal && !e.trap && (load_op||store_op))begin
        if((va&64'(size-1))!=0)begin e.trap=1;e.cause=store_op ? 6:4;e.tval=va;end
        else begin
          pa=translate(va,size,store_op,0,faulted,cause);
          if(atomic_op && amo!=2 && !faulted)begin
            bit read_fault;bit[63:0] read_cause,read_pa;
            read_pa=translate(va,size,0,0,read_fault,read_cause);
            if(read_fault)begin faulted=1;cause=read_cause==13 ? 15:7;end
          end
          if(faulted)begin e.trap=1;e.cause=cause;e.tval=va;end
          else begin
            lane=int'(pa[2:0]);data=bus_result_valid ? bus_result:memory.read(pa&~64'd7,8);
            e.mem_valid=1;e.mem_addr=pa;e.mem_mask=8'(((1<<size)-1)<<lane);
            e.mem_rdata=(store_op&&!atomic_op) ? 0:data;
            if(atomic_op)begin
              old=data>>(lane*8);if(size==4)old={{32{old[31]}},old[31:0]};
              v=old;
              if(amo==2)begin
                reservation_valid=1;reservation_address=pa&~64'd15;
                reservation_byte_address=pa;reservation_bytes=32'(size);
              end
              else if(amo==3)begin
                handled=bus_result_valid ? bus_sc_success:(reservation_valid&&reservation_byte_address==pa&&reservation_bytes==32'(size));
                v=handled ? 0:1;store_op=handled;
                e.mem_rdata=0;if(!handled)e.mem_mask=0;
                reservation_valid=0;new_value=b;
              end else begin
                if(size==4)b={{32{b[31]}},b[31:0]};
                case(amo)
                  0:new_value=old+b;1:new_value=b;4:new_value=old^b;8:new_value=old|b;12:new_value=old&b;
                  16:new_value=$signed(old)<$signed(b) ? old:b;20:new_value=$signed(old)>$signed(b) ? old:b;
                  24:new_value=old<b ? old:b;28:new_value=old>b ? old:b;default:new_value=0;
                endcase
                reservation_valid=0;
              end
              if(store_op)b=new_value;
            end else if(load_op)begin
              v=data>>(lane*8);
              if(fp_memory)v=size==4 ? {32'hffffffff,v[31:0]}:v;
              else case(funct3)0:v=64'($signed(v[7:0]));1:v=64'($signed(v[15:0]));2:v=64'($signed(v[31:0]));
                4:v={56'b0,v[7:0]};5:v={48'b0,v[15:0]};6:v={32'b0,v[31:0]};default:;endcase
            end
            if(store_op)begin
              e.mem_write=1;e.mem_wdata=b<<(lane*8);
              memory.masked_write(pa,e.mem_wdata,e.mem_mask);store_events++;
              if(reservation_address==(pa&~64'd15))reservation_valid=0;
            end else if(load_op)load_events++;
            if(fp_memory&&load_op)dirty_fp=1;
          end
        end
      end
      bus_result_valid=0;
      if(e.trap)return trap_entry(e);
      e.next_pc=next_pc;
      if(rd_write&&rd!=0)begin e.rd_write=1;e.rd=5'(rd);e.rd_data=v;x[rd]=v;end
      if(fd_write)begin e.fp_write=1;e.fd=5'(rd);e.fd_data=v;f[rd]=v;end
      if(dirty_fp)begin state.mstatus[14:13]=3;state.mstatus[63]=1;state.fcsr[4:0]|=e.fflags;end
      if(!inhibit)state.minstret++;
      pc=next_pc;order++;integer_events++;previous_cycle=sampled_cycle;
      return e;
    endfunction
    function string check(input retire_t got);
      retire_t e;
      e=step(got);
      time_interval_valid=0;
      if(got.order!=e.order||got.pc!=e.pc||got.next_pc!=e.next_pc||got.insn!=e.insn||got.length!=e.length||got.privilege!=e.privilege)
        return $sformatf("identity/order pc=%h/%h next=%h/%h insn=%h/%h len=%d/%d mode=%d/%d order=%d/%d",got.pc,e.pc,got.next_pc,e.next_pc,got.insn,e.insn,got.length,e.length,got.privilege,e.privilege,got.order,e.order);
      if(got.trap!=e.trap||got.interrupt_taken!=e.interrupt_taken||(e.trap&&(got.cause!=e.cause||got.tval!=e.tval)))
        return $sformatf("trap pc=%h got=%b/%h/%h expected=%b/%h/%h",e.pc,got.trap,got.cause,got.tval,e.trap,e.cause,e.tval);
      if(got.rd_write!=e.rd_write||(e.rd_write&&(got.rd!=e.rd||got.rd_data!=e.rd_data)))
        return $sformatf("integer pc=%h rd=%d/%d value=%h/%h",e.pc,got.rd,e.rd,got.rd_data,e.rd_data);
      if(got.fp_write!=e.fp_write||got.fflags!=e.fflags||(e.fp_write&&(got.fd!=e.fd||got.fd_data!=e.fd_data)))
        return $sformatf("FP pc=%h value=%h/%h flags=%h/%h",e.pc,got.fd_data,e.fd_data,got.fflags,e.fflags);
      if(!e.trap && (got.mem_valid!=e.mem_valid || (e.mem_valid &&
          (got.mem_addr!=e.mem_addr||got.mem_write!=e.mem_write||got.mem_mask!=e.mem_mask||
           got.mem_rdata!=e.mem_rdata||(e.mem_write&&((got.mem_wdata^e.mem_wdata)&mask64(e.mem_mask))!=0)))))
        return $sformatf("memory pc=%h addr=%h/%h write=%b/%b mask=%h/%h read=%h/%h data=%h/%h",e.pc,got.mem_addr,e.mem_addr,got.mem_write,e.mem_write,got.mem_mask,e.mem_mask,got.mem_rdata,e.mem_rdata,got.mem_wdata,e.mem_wdata);
      if(e.trap&&(got.rd_write||got.fp_write||got.mem_write||got.mem_mask!=0))return "fault has an architectural side effect";
      return "";
    endfunction
    function bit[63:0] mask64(input bit[7:0] mask);
      bit[63:0] v;v=0;for(int k=0;k<8;k++)if(mask[k])v[k*8+:8]=8'hff;return v;
    endfunction
  endclass
endpackage

