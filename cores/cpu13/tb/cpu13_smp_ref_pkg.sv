`timescale 1ns/1ps
package cpu13_smp_ref_pkg;
  import cpu05_pkg::*;import cpu05_ref_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;
  /* verilator lint_off DECLFILENAME */
  // Independent lifetime and byte provenance beside each architectural model.
  // This model never calls the DUT's decoder, LSQ or load-extension helpers.
  class smp_owners;
    typedef struct packed {
      bit live,complete,launched,pa_known,data_ready,load_started,replay_required,atomic_valid,atomic_sc,offered;
      bit fused;bit[63:0] fused_expected;
      uop_t uop;bit[2:0][63:0] source,initial_value;result_t result;
      bit[63:0] pa,data,word,serial;bit[7:0] mask;bit[7:0][63:0] providers;data_req_t offer_payload;
    } entry_t;
    entry_t owner[bit[63:0]];
    rv64_model isa;
    int checks,allocations,loads,forwards,replays,stale_results,retired_memory,killed,offers,held_replays;
    bit[63:0] last_token;
    function new(input rv64_model reference_value);isa=reference_value;last_token=0;endfunction
    function void require(input bit condition,input string message_text);
      checks++;if(!condition)$fatal(1,"CPU11_SMP_OWNER %s",message_text);
    endfunction
    function bit[31:0] insn(input bit[63:0] token);
      bit legal;
      return owner[token].uop.length==2?expand64(owner[token].uop.raw[15:0],legal):owner[token].uop.raw;
    endfunction
    function bit ordinary(input bit[63:0] token);
      bit[31:0] i;i=insn(token);return i[6:0] inside {7'h03,7'h23,7'h07,7'h27};
    endfunction
    function bit store(input bit[63:0] token);
      bit[31:0] i;i=insn(token);return i[6:0] inside {7'h23,7'h27};
    endfunction
    function bit[63:0] first();
      bit[63:0] t;t=0;foreach(owner[k])if(owner[k].live&&(t==0||k<t))t=k;return t;
    endfunction
    function bit[63:0] operand(input bit[63:0] token,input int source,output bit ready);
      bit[63:0] producer;producer=owner[token].source[source];ready=1;
      if(producer==0)return owner[token].initial_value[source];
      require(owner.exists(producer)!=0,"source producer lifetime exists");ready=owner[producer].complete;
      return owner[producer].result.value;
    endfunction
    function void allocate(input allocation_t allocation_value);
      bit[63:0] token,latest;entry_t e;
      if(!allocation_value.valid)return;
      token=allocation_value.token;e='0;e.live=1;e.uop=allocation_value.uop;
      require(token==last_token+1&&!owner.exists(token),"unique monotonic allocation token");
      for(int s=0;s<3;s++)begin
        latest=0;
        if(e.uop.source_used[s])begin
          foreach(owner[t])if(owner[t].live&&owner[t].uop.destination_valid&&owner[t].uop.destination_fp==e.uop.source_fp[s]&&owner[t].uop.destination==e.uop.source_reg[s]&&t>latest)latest=t;
          e.initial_value[s]=e.uop.source_fp[s]?isa.f[e.uop.source_reg[s]]:isa.x[e.uop.source_reg[s]];
        end
        require(allocation_value.source_token[s]==latest,"youngest older architectural source version");e.source[s]=latest;
      end
      e.complete=e.uop.fault;owner[token]=e;last_token=token;allocations++;
    endfunction
    function void issue(input issue_t issued);
      bit ready;bit[63:0] expected,t;t=issued.token;
      require(owner.exists(t)&&owner[t].live&&!owner[t].launched&&owner[t].uop==issued.uop,"exact unlaunched issue owner");
      for(int s=0;s<3;s++)if(issued.uop.source_used[s])begin
        expected=operand(t,s,ready);require(ready&&issued.source_token[s]==owner[t].source[s]&&issued.operand[s]==expected,"ready source value belongs to captured version");
      end
      owner[t].launched=1;
    endfunction
    function void fusion_issue(input cpu13_fusion_pkg::fusion_request_t request);
      bit[63:0] a,b,upper;bit[31:0] i,j;
      a=request.first_token;b=request.second_token;
      require(owner.exists(a)&&owner.exists(b)&&owner[a].live&&owner[b].live&&!owner[a].launched&&!owner[b].launched&&b==a+1,
        "fusion has two ordered exact live unlaunched owners");
      require(owner[a].uop==request.first_uop&&owner[b].uop==request.second_uop,"fusion carries unchanged original instructions");
      i=insn(a);j=insn(b);
      require(i[6:0]==7'h37&&j[6:0]==7'h13&&j[14:12]==0&&i[11:7]!=0&&j[11:7]==i[11:7]&&j[19:15]==i[11:7]&&
        owner[b].source[0]==a&&owner[b].uop.pc==owner[a].uop.pc+64'(owner[a].uop.length)&&
        !owner[a].uop.fault&&!owner[b].uop.fault&&owner[a].uop.privilege==owner[b].uop.privilege,
        "raw LUI/ADDI semantics authorize the internal producer edge");
      upper={{32{i[31]}},i[31:12],12'b0};
      owner[a].fused=1;owner[b].fused=1;owner[a].fused_expected=upper;owner[b].fused_expected=upper+{{52{j[31]}},j[31:20]};
      owner[a].launched=1;owner[b].launched=1;
    endfunction
    function void memory_issue(input bit[63:0] token);
      require(owner.exists(token)!=0,"memory issue has a lifetime");
      if(owner[token].live)begin require(ordinary(token)&&!owner[token].launched,"single ordinary memory launch");owner[token].launched=1;end
    endfunction
    function void result(input result_t r);
      require(owner.exists(r.token)!=0,"completion has a lifetime");
      if(owner[r.token].live)begin
        require(owner[r.token].launched&&!owner[r.token].complete,"completion belongs to launched unfinished owner");
        if(owner[r.token].fused)require(r.value==owner[r.token].fused_expected&&!r.fault&&
          r.next_pc==owner[r.token].uop.pc+64'(owner[r.token].uop.length),"independent fused original-boundary value");
        owner[r.token].complete=1;owner[r.token].result=r;
      end else stale_results++;
    endfunction
    function void translation(input memory_event_t e,input rv64_memory coherent);
      rv64_model walk;bit ready,faulted;bit[63:0] va,pa,cause,imm,base;bit[31:0] i;bit[63:0] t;
      if(!e.valid)return;t=e.token;i=insn(t);
      require(owner.exists(t)&&owner[t].live,"translation has a live owner");
      base=operand(t,0,ready);require(ready,"translated source address is ready");
      imm=store(t)?{{52{i[31]}},i[31:25],i[11:7]}:{{52{i[31]}},i[31:20]};va=base+imm;
      walk=new isa;walk.memory=coherent;pa=walk.translate(va,1<<int'(i[13:12]),store(t),0,faulted,cause);
      require(faulted==e.fault&&(!faulted||(e.cause==cause&&e.tval==va)),"independent translation permission and fault");
      if(faulted)return;
      require(pa==e.pa,"independent physical page identity");owner[t].pa=pa;owner[t].pa_known=1;
      owner[t].mask=8'(((1<<(1<<int'(i[13:12])))-1)<<int'(pa[2:0]));
      if(store(t))foreach(owner[l])if(owner[l].live&&(owner[l].load_started||owner[l].offered)&&l>t&&!store(l)&&owner[l].pa[63:3]==pa[63:3])begin
        for(int b=0;b<8;b++)if(owner[t].mask[b]&&t>owner[l].providers[b])owner[l].replay_required=1;
      end
    endfunction
    function automatic bit[7:0][63:0] select_providers(input bit[63:0] token);
      bit[7:0][63:0] selected;bit[63:0] byte_address;bit[31:0] i;
      selected='0;
      // Independent byte-address intervals and dynamic age, not the DUT's
      // supplied source token or mask, choose each eligible older writer.
      for(int b=0;b<8;b++)begin
        byte_address=(owner[token].pa&~64'd7)+64'(b);
        foreach(owner[st])if(owner[st].live&&st<token&&ordinary(st)&&store(st)&&owner[st].pa_known)begin
          i=insn(st);
          if(byte_address>=owner[st].pa&&byte_address<owner[st].pa+(64'd1<<i[13:12])&&st>selected[b])selected[b]=st;
        end
      end
      return selected;
    endfunction
    function void offer(input bit valid,input data_req_t request_value);
      bit[63:0] t;bit[31:0] i;
      if(!valid)return;t=request_value.token;
      require(owner.exists(t)!=0,"cache offer has an exact dynamic owner");
      if(owner[t].offered)begin
        require(owner[t].offer_payload==request_value,"held/draining cache offer preserves its original payload");return;
      end
      require(owner[t].live&&ordinary(t)&&owner[t].pa_known&&!owner[t].load_started,"new cache offer belongs to a translated live memory instruction");
      i=insn(t);
      require(request_value.request.addr==owner[t].pa&&request_value.request.size=={1'b0,i[13:12]}&&
        request_value.request.kind==(store(t)?MEM_WRITE:MEM_READ),"cache offer address, access kind and width");
      owner[t].offered=1;owner[t].offer_payload=request_value;
      if(!store(t))owner[t].providers=select_providers(t);
      offers++;
    endfunction
    function void launch(input memory_event_t e,input rv64_memory coherent,input bit[63:0] serial);
      bit[63:0] t,source,value;bit ready;bit[7:0][63:0] expected_providers;
      if(!e.valid)return;t=e.token;
      require(owner.exists(t)&&owner[t].pa_known&&owner[t].pa==e.pa&&owner[t].mask==e.mask,"launch has exact translated owner and byte mask");
      require(store(t)==e.store,"launch retains instruction direction");
      if(e.store)begin
        value=operand(t,1,ready);require(ready&&owner[t].live&&t==first()&&e.head,"store is ready and irrevocably oldest");
        owner[t].data=value;owner[t].data_ready=1;
        require(((e.value^(value<<(int'(e.pa[2:0])*8)))&isa.mask64(e.mask))==0,"authorized store data bytes");
      end else begin
        require(!owner[t].load_started,"load launches only once");owner[t].load_started=1;owner[t].word=coherent.read(e.pa&~64'd7);owner[t].serial=serial;
        expected_providers=owner[t].offered?owner[t].providers:select_providers(t);
        require(e.byte_source==expected_providers,"independent youngest older byte providers at offer/execute boundary");
        for(int b=0;b<8;b++)begin
          source=expected_providers[b];owner[t].providers[b]=source;
          require(e.forward_mask[b]==(source!=0),"known youngest byte provider cannot be silently omitted");
          if(e.forward_mask[b])begin
            require(source!=0&&source<t&&owner.exists(source)&&store(source)&&owner[source].pa_known&&owner[source].pa[63:3]==e.pa[63:3]&&owner[source].mask[b],"forwarded byte belongs to an older matching store");
            value=operand(source,1,ready);require(ready,"forwarded store byte is independently ready");
            owner[t].word[b*8+:8]=8'(value>>(8*(b-int'(owner[source].pa[2:0]))));forwards++;
          end else require(source==0,"no unavailable forwarded store byte");
        end
        if(e.pa[63:31]!=33'd1)require(t==first(),"device read is oldest");loads++;
      end
    endfunction
    function void replay(input memory_event_t e);
      if(!e.valid)return;
      require(owner.exists(e.token)&&owner[e.token].live&&(owner[e.token].load_started||owner[e.token].offered)&&!store(e.token),"replay names an executed or held live load");
      require(owner[e.token].replay_required,"independent late-store/probe search requires the replay");
      foreach(owner[t])if(owner[t].live&&owner[t].replay_required)require(e.token<=t,"replay selects the oldest contaminated reader");
      if(!owner[e.token].load_started)held_replays++;
      replays++;
    endfunction
    function void remote_write(input bit[63:0] address);
      foreach(owner[t])if(owner[t].live&&(owner[t].load_started||owner[t].offered)&&!store(t)&&owner[t].pa[63:4]==address[63:4])owner[t].replay_required=1;
    endfunction
    function void recover(input bit[63:0] cutoff,input bit inclusive);
      foreach(owner[t])if(owner[t].live&&(cutoff==0||t>cutoff||(inclusive&&t==cutoff)))begin owner[t].live=0;killed++;end
    endfunction
    function void atomic(input bit[63:0] word_value,input bit success,input bit[63:0] serial);
      bit[63:0] t;bit[31:0] i;t=first();i=insn(t);
      require(t!=0&&owner[t].launched&&i[6:0]==7'h2f&&!owner[t].atomic_valid,"atomic serialized with one oldest owner");
      owner[t].atomic_valid=1;owner[t].atomic_sc=success;owner[t].word=word_value;owner[t].serial=serial;
    endfunction
    function string retire(input retire_t e,input bit[63:0] token);
      bit[31:0] i;string mismatch;
      require(token==first()&&owner[token].live&&owner[token].complete,"retirement is the completed oldest lifetime");
      require(owner[token].uop.pc==e.pc&&owner[token].uop.raw==e.insn,"retirement matches instruction bytes and PC");
      require(!owner[token].replay_required,"invalidated load cannot retire before recovery");
      i=insn(token);isa.bus_result_valid=0;
      if(e.mem_valid)begin
        if(i[6:0]==7'h2f)begin require(owner[token].atomic_valid,"retired atomic has independent serialization event");isa.bus_result_valid=1;isa.bus_result=owner[token].word;isa.bus_sc_success=owner[token].atomic_sc;end
        else if(!store(token))begin
          require(owner[token].load_started&&owner[token].pa==e.mem_addr,"retired load has a translated launch");
          isa.bus_result_valid=1;isa.bus_result=owner[token].word;
        end
        retired_memory++;
      end
      mismatch=isa.check(e);owner[token].live=0;
      if(e.trap||owner[token].result.serial_flush)recover(0,1);
      return mismatch;
    endfunction
  endclass
endpackage
