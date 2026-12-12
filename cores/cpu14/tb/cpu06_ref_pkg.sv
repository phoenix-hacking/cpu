`timescale 1ns/1ps
package cpu06_ref_pkg;
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu06_pkg::*;
  /* verilator lint_off DECLFILENAME */
  class coherent_model;
    rv64_memory memory;
    bit reserved[2];bit [63:0] address[2];bit [2:0] size[2];
    bit [63:0] next_serial;
    int unsigned checked,reads,writes,atomics,interventions,invalidations;
    function new(input rv64_memory mem);
      memory=mem;next_serial=0;checked=0;reads=0;writes=0;atomics=0;interventions=0;invalidations=0;
      foreach(reserved[h])begin reserved[h]=0;address[h]=0;size[h]=0;end
    endfunction
    function bit [63:0] arithmetic(input mem_req_t r,input bit [63:0] old_word);
      bit [31:0] a,b,c;bit [63:0] x,y,z,result;
      a=r.addr[2]?old_word[63:32]:old_word[31:0];b=r.addr[2]?r.wdata[63:32]:r.wdata[31:0];
      x=old_word;y=r.wdata;c=0;z=0;
      case(r.amo)
        0:begin c=a+b;z=x+y;end 1:begin c=b;z=y;end
        4:begin c=a^b;z=x^y;end 8:begin c=a|b;z=x|y;end 12:begin c=a&b;z=x&y;end
        16:begin c=$signed(a)<$signed(b)?a:b;z=$signed(x)<$signed(y)?x:y;end
        20:begin c=$signed(a)>$signed(b)?a:b;z=$signed(x)>$signed(y)?x:y;end
        24:begin c=a<b?a:b;z=x<y?x:y;end 28:begin c=a>b?a:b;z=x>y?x:y;end
        default:$fatal(1,"CPU06 independent model received unknown AMO");
      endcase
      result=z;
      if(r.size==2)begin result=old_word;if(r.addr[2])result[63:32]=c;else result[31:0]=c;end
      return result;
    endfunction
    function string observe(input coherence_event_t e,input bit expected_error=0);
      mem_req_t r;bit [63:0] old_value,new_value;bit success,writing;int h;
      r=e.request;h=int'(e.master);
      if(!e.valid||h>2)return "invalid coherence event";
      if(e.serial!=next_serial)return "duplicate or stale serialization identity";
      next_serial++;checked++;
      if(e.response.id!=r.id)return "response attached to wrong request";
      if(e.response.error!=expected_error)return "unexpected coherence error result";
      if(e.response.sc_success&&(r.kind!=MEM_SC||expected_error))return "SC success asserted on a different or failed operation";
      if(e.dirty_intervention)interventions++;if(e.invalidated)invalidations++;
      if(expected_error)begin if(h<2)reserved[h]=0;return "";end
      old_value=memory.read(r.addr&~64'd7);new_value=old_value;
      success=0;
      if(h<2)success=reserved[h]&&address[h]==r.addr&&size[h]==r.size;
      writing=r.kind inside {MEM_WRITE,MEM_AMO} || (r.kind==MEM_SC&&success);
      if(r.kind inside {MEM_READ,MEM_LR,MEM_AMO})begin
        if(e.response.rdata!=old_value)return $sformatf("CPU06_DIRTY_VALUE addr=%h observed=%h expected=%h",r.addr,e.response.rdata,old_value);
        reads++;
      end
      if(r.kind==MEM_SC)begin
        if(e.response.sc_success!=success)return "SC success disagrees with independent reservation";
        reserved[h]=0;
      end
      if(writing)begin
        if(r.kind==MEM_AMO)begin new_value=arithmetic(r,old_value);atomics++;end
        else for(int b=0;b<8;b++)if(r.wstrb[b])new_value[b*8+:8]=r.wdata[b*8+:8];
        if(r.addr>=MSIP_BASE&&r.addr<MSIP_BASE+8)new_value&=64'h0000000100000001;
        memory.write(r.addr&~64'd7,new_value);writes++;
        foreach(reserved[k])if(address[k][63:4]==r.addr[63:4])reserved[k]=0;
      end
      if(r.kind==MEM_LR)begin reserved[h]=1;address[h]=r.addr;size[h]=r.size;end
      return "";
    endfunction
    function string check_entry(input cache_entry_t e);
      if(e.state==MSI_I)return "";
      if(e.data[63:0]!=memory.read(e.base)||e.data[127:64]!=memory.read(e.base+8))
        return $sformatf("CPU06_PRIVATE_VALUE base=%h",e.base);
      return "";
    endfunction
    function string check_pair(input cache_entry_t a,b);
      if(a.state!=MSI_I&&b.state!=MSI_I&&a.base==b.base&&
          (a.state!=MSI_S||b.state!=MSI_S||a.data!=b.data))return "CPU06_PERMISSION incompatible owners";
      return "";
    endfunction
  endclass
endpackage
