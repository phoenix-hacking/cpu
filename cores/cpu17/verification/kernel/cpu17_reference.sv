`timescale 1ns/1ps
// Standalone trace consumer. No DUT packages or implementation functions.
// The Q order is the home bank linearization order, never a global order
// imposed on retirement. A must deliver the exact snapshot for its owner.
module cpu17_reference;
  localparam logic [63:0] BASE=64'h80000000, ENTRY=64'h80200000, VA=64'hffffffff80000000;
  localparam logic [31:0] WFI=32'h10500073;
  string image,log_path,tag;
  int fd,cycle,last_cycle,leader,nreq,nrsp,mutant;
  bit diff,stopped[2];
  logic [63:0] ram[2097152];
  logic [63:0] pc,next_pc,addr,value,rdata,wdata,cause,satp,scratch,ordinal,expected[2];
  logic [31:0] insn;
  int len,priv,wr,rd,mv,mw,mask,trap,fp,records[2];
  `include "differential.svh"

  typedef struct packed {
    bit busy;
    int h,id;
    logic [63:0] ticket,data;
    bit success;
  } reservation_t;
  reservation_t slot[64];
  bit linked[2];
  logic [63:0] link_addr[2];
  logic [63:0] start_pc,callin_pc,primary_pc,secondary_pc,output_pa,lottery_pa,boot_pa;
  logic [63:0] message[3],pgd[2];
  int machine[2],supervisor[2],high[2],reloc[2],entry[2],votes[2];
  int reached[2],probe[2],marked[2],vsteps[2],lanes[2],sent,received;
  int total_loads,total_writes,fetches;
  function automatic logic [63:0] phys(logic [63:0] a);
    return a[63] ? a-VA+ENTRY : a;
  endfunction
  function automatic logic [63:0] peek(logic [63:0] a);
    return ram[a[23:3]];
  endfunction
  task automatic sample_request();
    int h,epoch,id,payload,fetch,kind,size,be,fn,k;
    logic [63:0] ticket,a,b,old,y;
    bit success,change;
    if($fscanf(fd,"%x %x %x %x %x %x %x %x %x %x %x %x %x",cycle,h,epoch,ticket,id,payload,
         fetch,kind,a,size,b,be,fn)!=13) $fatal(1,"G17_SHORT_Q");
    k=int'(ticket[5:0]);
    if(h<0 || h>1 || epoch!=17 || ticket!=64'(nreq) || id!=payload || slot[k].busy ||
       a<BASE || a>=BASE+64'h1000000 || (fetch!=0 && kind!=0)) $fatal(1,"G17_REQUEST_ID");
    nreq++;
    old=peek(a);
    y=b; success=0; change=0;
    case(kind)
      0: if(fetch!=0) fetches++; else total_loads++;
      1: begin
        change=1;
        if(diff) begin
          if(accepted_stores[h]>=32 || size!=3) $fatal(1,"G17_STORE_COUNT");
          bus_stores[h][accepted_stores[h]]=b;
          if(a==DATA+256+64'(stride*h)) begin
            if(flags[h]!=0) $fatal(1,"G17_LATE_PAYLOAD");
            accepted_stores[h]++;
          end else if(a==DATA+64'(stride*h)) begin
            if(accepted_stores[h]!=7+seed%19 || b!=1 || flags[h]!=0) $fatal(1,"G17_PUBLISH");
            published[h]=peek(a+256);
            flags[h]++;
            accepted_stores[h]++;
          end else $fatal(1,"G17_UNEXPECTED_WRITE");
        end else if(a>=output_pa && a<output_pa+32 && size==2) begin
          if(mutant==5 && lanes[h]==1) b^=64'h100000001;
          if(a!=output_pa+64'(16*h+4*lanes[h]) || lanes[h]>=4 || vsteps[h]!=3 ||
             b[32*a[2]+:32]!=4+28*h+2*lanes[h]) $fatal(1,"G17_VECTOR_DATA");
          lanes[h]++;
        end
      end
      2: begin
        if(!diff || size!=3 || a!=DATA+768+64'(stride*h) || linked[h]) $fatal(1,"G17_LR");
        linked[h]=1; link_addr[h]=a;
      end
      3: begin
        success=linked[h] && link_addr[h]==a;
        if(!diff || size!=3 || !success || b!=published[1-h]) $fatal(1,"G17_SC");
        linked[h]=0; change=success;
      end
      4: begin
        if(fn!=0 || b!=1 || amo_count[h]!=0 ||
           (diff ? (a!=DATA+512 || size!=3) : (a!=lottery_pa || size!=2 || a[2])))
          $fatal(1,"G17_AMO");
        amo_count[h]++;
        amo_old[h]=size==3 ? old : {32'b0,old[31:0]};
        y=old+1;
        change=1;
      end
      default:$fatal(1,"G17_MEMORY_KIND");
    endcase
    if(change) begin
      if(size<0 || size>3 || be!=(((1<<(1<<size))-1)<<a[2:0])) $fatal(1,"G17_MASK");
      for(int j=0;j<8;j++) if(be[j]) ram[a[23:3]][j*8+:8]=y[j*8+:8];
      for(int i=0;i<2;i++) if(link_addr[i][63:4]==a[63:4]) linked[i]=0;
      total_writes++;
    end
    slot[k]='{1'b1,h,id,ticket,old,success};
  endtask
  task automatic sample_response();
    int h,epoch,id,payload,sc,err,k;
    logic [63:0] ticket,data;
    if($fscanf(fd,"%x %x %x %x %x %x %x %x %x",cycle,h,epoch,ticket,id,payload,data,sc,err)!=9)
      $fatal(1,"G17_SHORT_A");
    k=int'(ticket[5:0]);
    if(mutant==1 && nrsp==0) h=1-h;
    if(mutant==2 && nrsp==3) data^=1;
    if(!slot[k].busy || epoch!=17 || slot[k].ticket!=ticket || slot[k].h!=h || id!=payload ||
       slot[k].id!=id || err!=0) $fatal(1,"G17_RETURN_ID");
    if(slot[k].data!=data || int'(slot[k].success)!=sc)
      $fatal(1,"G17_RETURN_VALUE ticket=%h got=%h wanted=%h",ticket,data,slot[k].data);
    slot[k].busy=0;
    nrsp++;
  endtask
  task automatic kernel_step(int h);
    bit main_hart;
    int role;
    logic [63:0] token;
    main_hart=h==leader;
    role=int'(!main_hart);
    if(priv==3) begin
      if(supervisor[h]!=0 || trap!=0 || pc!=BASE+4*64'(machine[h]) ||
         (machine[h]==3 && (rd!=10 || wr!=1 || value!=64'(h)))) $fatal(1,"G17_FIRMWARE");
      machine[h]++;
      return;
    end
    if(priv!=1) $fatal(1,"G17_KERNEL_PRIV");
    if(supervisor[h]==0 && (machine[h]!=16 || pc!=ENTRY)) $fatal(1,"G17_ENTRY");
    if(pc==ENTRY) entry[h]++;
    supervisor[h]++;
    if(trap!=0) begin
      if(cause!=12 || pc[63] || satp[63:60]!=8 || next_pc!=pc-ENTRY+VA || wr!=0 || mv!=0)
        $fatal(1,"G17_RELOCATION");
      reloc[h]++;
      return;
    end
    if(pc[63]) begin
      if(satp[63:60]!=8 || reloc[h]!=1) $fatal(1,"G17_TRANSLATION");
      high[h]++;
    end else if(reloc[h]!=0) $fatal(1,"G17_LOW_PC");
    if(insn[6:0]==7'h2f) begin
      if(addr!=lottery_pa || mv!=1 || mw!=1 || wr!=1 || value!=64'(role) ||
         value!=amo_old[h] || amo_count[h]!=1) $fatal(1,"G17_ELECTION");
      votes[h]++;
    end
    if(pc==start_pc || pc==callin_pc) begin
      if(pc!=(main_hart ? start_pc : callin_pc) || votes[h]!=1 || high[h]==0 ||
         satp!=(64'h8000000000000000 | (pgd[role]>>12)) ||
         (!main_hart && marked[leader]==0)) $fatal(1,"G17_LINUX_ENTRY");
      if(reached[h]!=0) $fatal(1,"G17_DUP_ENTRY");
      reached[h]=cycle;
    end
    if(pc==primary_pc || pc==secondary_pc) begin
      if(pc!=(main_hart ? primary_pc : secondary_pc) || reached[h]==0 || probe[h]!=0)
        $fatal(1,"G17_HOOK_ORDER");
      probe[h]=cycle;
    end
    if(probe[h]==0) return;
    if(insn[31:20]==12'h140 && insn[14:12]==1 && insn[6:0]==7'h73) begin
      if(marked[h]==0 && scratch==(main_hart ? 64'h171 : 64'h172)) marked[h]=1;
      else if(marked[h]==1 && vsteps[h]==4 && scratch==(main_hart ? 64'h17a : 64'h17b)) marked[h]=2;
      else $fatal(1,"G17_MARKER");
    end
    for(int j=0;j<3;j++) if(mv!=0 && addr==message[j]) begin
      token=j==0 ? 64'h631 : j==1 ? 64'h432 : 64'h745;
      if(mw!=0) begin
        if(role!=j%2 || sent!=j || received!=j || wdata!=token) $fatal(1,"G17_RELEASE_ORDER");
        sent++;
      end else if(value!=0) begin
        if(role==j%2 || received!=j || sent!=j+1 || value!=token || wr!=1)
          $fatal(1,"G17_REPLY_ORDER");
        received++;
      end
    end
    if(insn[6:0] inside {7'h07,7'h27,7'h57}) begin
      if(marked[h]!=1 || received<(main_hart ? 2 : 1)) $fatal(1,"G17_VECTOR_ORDER");
      case(vsteps[h])
        0:if(insn!=32'hc10276d7 || wr!=1 || value!=4) $fatal(1,"G17_VL");
        1:if(insn!=32'h02076407) $fatal(1,"G17_VLE");
        2:if(insn!=32'h0280b457) $fatal(1,"G17_VADD");
        3:if(insn!=32'h0207e427 || lanes[h]!=4) $fatal(1,"G17_VSE");
        default:$fatal(1,"G17_EXTRA_VECTOR");
      endcase
      vsteps[h]++;
    end
    if(insn==WFI) begin
      if(marked[h]!=2) $fatal(1,"G17_STOP");
      stopped[h]=1;
    end
  endtask

  task automatic retire_step();
    int h;
    logic [63:0] pa;
    logic [127:0] pair;
    if($fscanf(fd,"%x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x",
        cycle,h,ordinal,pc,next_pc,insn,len,priv,wr,rd,value,mv,mw,addr,rdata,wdata,mask,trap,
        cause,satp,scratch,fp)!=22) $fatal(1,"G17_SHORT_R");
    if(h<0 || h>1 || stopped[h] || pc!=expected[h] || ordinal!=64'(records[h]))
      $fatal(1,"G17_PREFIX");
    if(mutant==3 && h==1 && wr==1 && rd==5) value^=1;
    if(mutant==4 && h==0 && wr==1 && rd==16) value^=1;
    if(mutant==6 && pc==callin_pc) priv=0;
    pa=phys(pc);
    if(pa<BASE || pa>=BASE+64'hfffff8 || pa[0]) $fatal(1,"G17_FETCH_RANGE");
    pair={peek(pa+8),peek(pa)}>>(8*pa[2:0]);
    if(trap==0 && (!(len inside {2,4}) || insn!=(len==2 ? {16'b0,pair[15:0]} : pair[31:0])))
      $fatal(1,"G17_FETCH_WORD pc=%h got=%h expected=%h",pc,insn,pair[31:0]);
    if(diff) step_arch(h); else kernel_step(h);
    expected[h]=next_pc;
    records[h]++;
  endtask
  task automatic finish_run();
    int c0,c1;
    if($fscanf(fd,"%x %x %x",cycle,c0,c1)!=3 || records[0]!=c0 || records[1]!=c1 ||
       nreq==0 || nreq!=nrsp || cycle<=last_cycle || $fscanf(fd,"%s",tag)==1)
      $fatal(1,"G17_END");
    if(diff) begin
      if(mutant==7) begin first[0]=0; first[1]=0; end
      if((first[0]|first[1])==0 || peek(DATA+512)!=2) $fatal(1,"G17_FENCED_SB");
    end else if(sent!=3 || received!=3 || peek(boot_pa)!=64'(leader) ||
                32'(peek(lottery_pa))!=2) $fatal(1,"G17_BOOT_HANDSHAKE");
    for(int h=0;h<2;h++) begin
      if(!stopped[h] || amo_count[h]!=1 || linked[h]) $fatal(1,"G17_INCOMPLETE");
      if(diff) begin
        if(loops[h]!=7+seed%19 || fences[h]!=3 || atomics[h]!=3 || acquired[h]!=1 ||
           visits[h]<1 || flags[h]!=1 || accepted_stores[h]!=retired_stores[h] ||
           published[h]!=private_word[h] || peek(DATA+64'(stride*h)+768)!=private_word[1-h])
          $fatal(1,"G17_DIFFERENTIAL");
        for(int j=0;j<retired_stores[h];j++)
          if(arch_stores[h][j]!=bus_stores[h][j]) $fatal(1,"G17_STORE_SEQUENCE");
        $display("G17_ARCH hart=%0d records=%0d loops=%0d polls=%0d first=%0d payload=%h",
                 h,records[h],loops[h],visits[h],first[h],published[h]);
      end else begin
        if(supervisor[h]==0 || machine[h]!=16 || high[h]==0 || entry[h]!=1 || votes[h]!=1 ||
           reloc[h]!=1 || reached[h]==0 || probe[h]<=reached[h] || marked[h]!=2 ||
           vsteps[h]!=4 || lanes[h]!=4) $fatal(1,"G17_KERNEL_PREFIX");
        for(int j=0;j<4;j++) if(32'(peek(output_pa+64'(16*h+4*j))>>(32*(j%2)))!=4+28*h+2*j)
          $fatal(1,"G17_VECTOR_MEMORY");
        $display("G17_KERNEL hart=%0d primary=%0d m=%0d s=%0d u=0 high=%0d relocation=%0d entry_cycle=%0d probe_cycle=%0d vector=%0d stores=%0d",
                 h,h==leader,machine[h],supervisor[h],high[h],reloc[h],reached[h],probe[h],vsteps[h],lanes[h]);
      end
    end
    $display("G17_REFERENCE_PASS cycles=%0d requests=%0d responses=%0d fetches=%0d reads=%0d writes=%0d",
             cycle,nreq,nrsp,fetches,total_loads,total_writes);
  endtask

  initial begin
    bit ended;
    if(!$value$plusargs("IMAGE=%s",image)) $fatal(1,"G17_IMAGE");
    diff=$test$plusargs("DIFF");
    if(!$value$plusargs("MUTANT=%d",mutant)) mutant=0;
    if(diff) begin
      if(!$value$plusargs("SEED=%d",seed)) $fatal(1,"G17_SEED");
      stride=seed%2==0 ? 8 : 64;
    end else if(!$value$plusargs("LEADER=%d",leader) ||
        !$value$plusargs("start_kernel=%h",start_pc) || !$value$plusargs("smp_callin=%h",callin_pc) ||
        !$value$plusargs("cpu17_primary=%h",primary_pc) || !$value$plusargs("cpu17_secondary=%h",secondary_pc) ||
        !$value$plusargs("cpu17_output=%h",output_pa) || !$value$plusargs("hart_lottery=%h",lottery_pa) ||
        !$value$plusargs("boot_cpu_hartid=%h",boot_pa) || !$value$plusargs("mailbox=%h",message[0]) ||
        !$value$plusargs("reply=%h",message[1]) || !$value$plusargs("probe_complete=%h",message[2]) ||
        !$value$plusargs("early_pg_dir=%h",pgd[0]) || !$value$plusargs("swapper_pg_dir=%h",pgd[1]))
      $fatal(1,"G17_SYMBOLS");
    if(diff && $test$plusargs("GENERATE")) generate_image();
    else begin
      if(!$value$plusargs("LOG=%s",log_path)) $fatal(1,"G17_TRACE");
      fd=$fopen(log_path,"r");
      if(fd==0) $fatal(1,"G17_OPEN");
      $readmemh(image,ram);
      for(int h=0;h<2;h++) expected[h]=BASE;
      while(!ended) begin
        if($fscanf(fd,"%s",tag)!=1) $fatal(1,"G17_TRUNCATED");
        case(tag)
          "Q":sample_request();
          "A":sample_response();
          "R":retire_step();
          "E":begin finish_run();ended=1;end
          default:$fatal(1,"G17_BAD_RECORD");
        endcase
        if(cycle<last_cycle) $fatal(1,"G17_TIME");
        last_cycle=cycle;
      end
      $fclose(fd);
    end
    $finish;
  end
endmodule
