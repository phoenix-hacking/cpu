// Generate a complete M/S program and check the CPU20 tile's real bus
// and retire log. The two harts have the same ASID and VA, different roots.
module cpu20_remap;
  localparam logic [63:0] BASE=64'h80000000;
  logic [31:0] code[24];
  int fd,scope;
  string image,trace;
  function automatic logic [63:0] root(int h);
    return BASE+65536+16384*64'(h);
  endfunction
  function automatic logic [63:0] frame(int h,bit small_page);
    return BASE+64'h200000*(1+2*64'(h)+64'(small_page));
  endfunction
  function automatic logic [63:0] datum(int h,bit small_page);
    return 64'h1122334455667700+64'(h)+16*64'(small_page);
  endfunction
  task automatic word(logic [63:0] address,data);
    $fdisplay(fd,"@%x %016x",(address-BASE)>>3,data);
  endtask
  task automatic program_image();
    fd=$fopen(image,"w");
    if(fd==0) $fatal(1,"W20_REMAP_IMAGE");
    for(int i=0;i<24;i+=2) word(BASE+4*64'(i),{code[i+1],code[i]});
    for(int h=0;h<2;h++) begin
      word(BASE+768+8*64'(h),64'h8000f00000000000 | (root(h)>>12));
      word(BASE+784+8*64'(h),root(h)+4096);
      word(BASE+800+8*64'(h),((root(h)+8192)>>2)|1);
      word(root(h)+16,64'h200000cf); // RAM identity map for supervisor code and tables
      word(root(h)+8,((root(h)+4096)>>2)|1);
      word(root(h)+4096,(frame(h,0)>>2)|'hc3);
      word(root(h)+8192,(frame(h,1)>>2)|'hc3);
      word(frame(h,0),datum(h,0));
      word(frame(h,1),datum(h,1));
    end
    $fclose(fd);
  endtask
  task automatic check();
    int inst[2],writes[2],before_load[2],after_load[2],ptes[2];
    int cycle,h,priv,len,wr,rd,mv,mw,end0,end1,fetch,kind,size,epoch,id,local_id;
    logic [63:0] pc,npc,order,data,ticket,addr,payload;
    logic [31:0] insn;
    string line;
    bit ended;
    fd=$fopen(trace,"r");
    if(fd==0) $fatal(1,"W20_REMAP_LOG");
    while($fgets(line,fd)!=0) begin
      if(ended) $fatal(1,"W20_REMAP_EXTRA");
      case(line[0])
        "Q": begin
          if($sscanf(line,"Q %x %x %x %x %x %x %x %x %x %x %x",cycle,h,epoch,ticket,local_id,
             id,fetch,kind,addr,size,payload)!=11 || h<0 || h>1) $fatal(1,"W20_REMAP_Q");
          if(kind!=0) begin
            if(kind!=1 || addr!=root(h)+4096 || payload!=(((root(h)+8192)>>2)|1) ||
               before_load[h]!=1 || size!=3) $fatal(1,"W20_REMAP_UPDATE");
            writes[h]++;
          end else if(addr==frame(h,0)) begin
            if(writes[h]!=0) $fatal(1,"W20_REMAP_STALE_PA");
            before_load[h]++;
          end else if(addr==frame(h,1)) begin
            if(writes[h]!=1 || ptes[h]==0) $fatal(1,"W20_REMAP_NEW_PA");
            after_load[h]++;
          end else if(addr==root(h)+8192) ptes[h]++;
          else if(addr>=BASE+65536 && addr!=root(h)+16 && addr!=root(h)+8 && addr!=root(h)+4096)
            $fatal(1,"W20_REMAP_CROSS_HART");
        end
        "R": begin
          if($sscanf(line,"R %x %x %x %x %x %x %x %x %x %x %x %x %x",cycle,h,order,pc,npc,insn,
             len,priv,wr,rd,data,mv,mw)!=13 || h<0 || h>1 || order!=64'(inst[h]) || order>=24 ||
             pc!=BASE+4*order || insn!=code[inst[h]] || len!=4 || priv!=(order<19 ? 3 : 1))
            $fatal(1,"W20_REMAP_RETIRE pc=%x insn=%x order=%d",pc,insn,order);
          if(order==19 || order==22) begin
            if(order==22 && $test$plusargs("STALE")) data=datum(h,0);
            if(wr!=1 || rd!=(order==19 ? 12 : 13) || mv!=1 || mw!=0 || data!=datum(h,order==22))
              $fatal(1,"W20_REMAP_DATA");
          end
          inst[h]++;
        end
        "A": ;
        "E": begin
          if($sscanf(line,"E %x %x %x",cycle,end0,end1)!=3 || end0!=24 || end1!=24)
            $fatal(1,"W20_REMAP_END");
          ended=1;
        end
        default: $fatal(1,"W20_REMAP_PARSE");
      endcase
    end
    $fclose(fd);
    for(int i=0;i<2;i++)
      if(!ended || inst[i]!=24 || writes[i]!=1 || before_load[i]!=1 || after_load[i]!=1 || ptes[i]!=1)
        $fatal(1,"W20_REMAP_MISSING");
    $display("W20_REMAP scope=%0d harts=2 split=2 loads=4 cycles=%0d",scope,cycle);
  endtask
  initial begin
    if(!$value$plusargs("IMAGE=%s",image) || !$value$plusargs("LOG=%s",trace) ||
       !$value$plusargs("SCOPE=%d",scope)) $fatal(1,"W20_REMAP_ARGS");
    // AUIPC, mhartid, three per-hart constants, target VA, TOR PMP,
    // SATP, MEPC and MPP. S-mode loads, splits, fences, reloads and stops.
    code='{'h00000a17,'hf14020f3,'h00309093,'h01408333,'h30033283,'h31033403,
           'h32033483,'h400003b7,'hfff00313,'h3b031073,'h00f00313,'h3a031073,
           'h18029073,'h04ca0513,'h34151073,'h00100593,'h00b59593,'h30059073,
           'h30200073,'h0003b603,'h00943023,'h12000073,'h0003b683,'h10500073};
    if(scope[0]) code[21][19:15]=7; // target VA
    if(scope[1]) begin
      // x6 has the configuration value 15 after TOR setup. Use ASID 15.
      code[21][24:20]=6;
    end
    if($test$plusargs("GENERATE")) program_image(); else check();
    $finish;
  end
endmodule
