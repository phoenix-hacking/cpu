// One image shared by two harts. Emit RV64 instructions here and independently
// decode the actual fetched words at retirement. Seed controls loop length,
// data, and false sharing (8 or 64 byte flag separation).
localparam logic [63:0] DATA=64'h8001_0000;
int seed,stride;
int generated;
logic [31:0] program_words[128];
task automatic emit(logic [31:0] w);
  program_words[generated++]=w;
endtask
task automatic imm(int rd,rs,n,f=0);
  emit({12'(n),5'(rs),3'(f),5'(rd),7'h13});
endtask
task automatic alu(int rd,a,b,funct,ext=0);
  emit({7'(ext),5'(b),5'(a),3'(funct),5'(rd),7'h33});
endtask
task automatic store64(int base,src,d);
  emit({d[11:5],5'(src),5'(base),3'd3,d[4:0],7'h23});
endtask
task automatic load64(int rd,base,d);
  emit({12'(d),5'(base),3'd3,5'(rd),7'h03});
endtask
task automatic jump_if(int r,int target,bit nz);
  int d;
  d=(target-generated)*4;
  emit({d[12],d[10:5],5'd0,5'(r),2'b0,nz,d[4:1],d[11],7'h63});
endtask
task automatic atomic(int fn,rd,base,src);
  emit({5'(fn),2'b11,5'(src),5'(base),3'd3,5'(rd),7'h2f});
endtask
task automatic generate_image();
  int head,file;
  emit(32'h00010097); // auipc x1,16
  emit(32'hf1402173); // csrr x2,mhartid
  imm(3,2,stride==8 ? 3 : 6,1);
  imm(4,3,stride,4);
  alu(20,1,4,0); alu(21,1,3,0);
  imm(5,2,seed); imm(6,0,-117); imm(7,0,7+seed%19);
  head=generated;
  alu(5,5,6,4); alu(5,5,7,0,1); alu(9,5,6,0,32);
  alu(10,9,5,7); alu(11,10,7,6); imm(6,11,-43);
  alu(6,6,2,4); // hart-specific data even when the loop converges
  store64(21,6,256); load64(12,21,256);
  imm(7,7,-1); jump_if(7,head,1);
  // Release a payload, then the flag. Each hart must see the other's
  // payload after acquiring its flag. Both first flag reads cannot be 0.
  emit(32'h0330000f); imm(14,0,1); store64(21,14,0); emit(32'h0330000f);
  head=generated;
  load64(15,20,0); jump_if(15,head,0);
  emit(32'h0330000f);
  load64(16,20,256);
  imm(17,1,512); atomic(0,18,17,14);
  imm(19,21,768); atomic(2,22,19,0); atomic(3,23,19,16);
  load64(24,19,0);
  emit(WFI);
  file=$fopen(image,"w");
  if(file==0) $fatal(1,"G17_GENERATE");
  $fdisplay(file,"@0");
  for(int j=0;j<generated;j+=2) $fdisplay(file,"%08x%08x",program_words[j+1],program_words[j]);
  $fclose(file);
endtask

// Independent architectural state per hart. Only globally serialized AMO
// results and the timing of the first flag read depend on interleaving.
logic [63:0] x[2][32],private_word[2],amo_old[2],published[2];
int fences[2],loops[2],visits[2],atomics[2],flags[2],acquired[2],first[2];
logic [63:0] bus_stores[2][32],arch_stores[2][32];
int accepted_stores[2],retired_stores[2],amo_count[2];
task automatic step_arch(int h);
  logic [63:0] a,b,y,i,dst,next_addr;
  logic [4:0] dest;
  bit write,mem,store;
  int peer;
  peer=1-h;
  a=x[h][insn[19:15]];
  b=x[h][insn[24:20]];
  dest=insn[11:7];
  i={{52{insn[31]}},insn[31:20]};
  next_addr=pc+4;
  write=1; mem=0; store=0; y=0; dst=0;
  if(trap!=0 || priv!=3 || len!=4 || fp!=0) $fatal(1,"G17_ARCH_FRAME");
  case(insn[6:0])
    7'h17: y=pc+{{32{insn[31]}},insn[31:12],12'b0};
    7'h73: if(insn==32'hf1402173) y=64'(h);
           else if(insn==WFI) begin write=0; stopped[h]=1; end
           else $fatal(1,"G17_ARCH_CSR");
    7'h13: case(insn[14:12])
      0:y=a+i;
      1:y=a<<i[5:0];
      4:y=a^i;
      default:$fatal(1,"G17_ARCH_IMM");
    endcase
    7'h33: case({insn[31:25],insn[14:12]})
      0:y=a+b;
      256:y=a-b;
      8:y=a*b;
      4:y=a^b;
      6:y=a|b;
      7:y=a&b;
      default:$fatal(1,"G17_ARCH_OP");
    endcase
    7'h23: begin
      write=0; mem=1; store=1;
      dst=a+{{52{insn[31]}},insn[31:25],insn[11:7]};
      if(wdata!=b || mask!=255) $fatal(1,"G17_ARCH_STORE");
      if(dst==DATA+64'(stride*h)+256) begin private_word[h]=b; loops[h]++; end
      else if(dst!=DATA+64'(stride*h) || b!=1 || fences[h]!=1) $fatal(1,"G17_RELEASE");
      if(retired_stores[h]>=32) $fatal(1,"G17_STORE_OVERFLOW");
      arch_stores[h][retired_stores[h]++]=b;
    end
    7'h03: begin
      mem=1;dst=a+i;
      if(dst==DATA+64'(stride*h)+256) y=private_word[h];
      else if(dst==DATA+64'(stride*peer)) begin
        if(fences[h]!=2 || value>1 || (value==1 && flags[peer]!=1))
          $fatal(1,"G17_FLAG");
        if(visits[h]++==0) first[h]=int'(value);
        if(value==1) acquired[h]++;
        y=value;
      end else if(dst==DATA+64'(stride*peer)+256) begin
        if(fences[h]!=3 || acquired[h]!=1 || value!=published[peer]) $fatal(1,"G17_ACQUIRE");
        y=published[peer];
      end else if(dst==DATA+64'(stride*h)+768) y=published[peer];
      else $fatal(1,"G17_ARCH_LOAD");
      if(rdata!=y || mask!=255) $fatal(1,"G17_ARCH_READ_DATA");
    end
    7'h2f: begin
      mem=1;dst=a;
      case(insn[31:27])
        0:begin y=amo_old[h];store=1;end
        2:y=0;
        3:begin y=0;store=1;end
        default:$fatal(1,"G17_ARCH_ATOMIC");
      endcase
      atomics[h]++;
    end
    7'h0f: begin write=0; fences[h]++; end
    7'h63: begin
      write=0;
      if((a==b)!=insn[12]) next_addr=pc+{{51{insn[31]}},insn[31],insn[7],insn[30:25],insn[11:8],1'b0};
    end
    default:$fatal(1,"G17_ARCH_DECODE");
  endcase
  if(next_pc!=next_addr || mv!=int'(mem) || mw!=int'(store) || (mem && addr!=dst))
    $fatal(1,"G17_ARCH_EFFECT pc=%h insn=%h addr=%h want=%h",pc,insn,addr,dst);
  if(wr!=int'(write) || (write && (rd!=int'(dest) || value!=y)))
    $fatal(1,"G17_ARCH_REGISTER h=%0d pc=%h x%0d got=%h want=%h",h,pc,dest,value,y);
  if(write && dest!=0) x[h][dest]=y;
endtask
