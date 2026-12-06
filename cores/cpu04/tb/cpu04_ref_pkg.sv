`timescale 1ns/1ps
// Independent architectural M/U oracle. No DUT CSR/PMP helper is called.
// ISA pin: 20250508, privileged machine v1.13 and Zicsr v2.0.
package cpu04_ref_pkg;
  import cpu01_pkg::cpu01_retire_t;
  import cpu03_ref_pkg::*;
  import cpu04_pkg::csr_state_t;

  /* verilator lint_off DECLFILENAME */
  class cpu04_reference extends cpu03_reference;
    csr_state_t arch;
    bit [7:0] shared_memory [16384];
    bit [63:0] sampled_cycle, sampled_instret, sampled_time;
    int unsigned csr_form_hits [6];
    int unsigned sync_traps, interrupt_traps, mret_hits, wfi_hits;
    int unsigned pmp_denials [3];

    function new();
      super.new();
      foreach(shared_memory[i]) shared_memory[i]=0;
      foreach(csr_form_hits[i]) csr_form_hits[i]=0;
      foreach(pmp_denials[i]) pmp_denials[i]=0;
      sync_traps=0; interrupt_traps=0; mret_hits=0; wfi_hits=0;
      reset_state();
    endfunction

    virtual function void reset_state(input bit [31:0] reset_pc=0);
      super.reset_state(reset_pc);
      arch='0; arch.privilege=3;
      sampled_cycle=0; sampled_instret=0; sampled_time=0;
    endfunction

    // Called once per active rising edge, before the retirement observation.
    // CSR reads sample the old counter; explicit writes later override the
    // entire increment exactly as an architectural counter write requires.
    function void tick(input bit [63:0] time_value,
                       input bit software_irq=0, timer_irq=0, external_irq=0);
      sampled_cycle=arch.mcycle;
      sampled_instret=arch.minstret;
      sampled_time=time_value;
      arch.mip=(software_irq ? 32'h8 : 0) |
               (timer_irq ? 32'h80 : 0) | (external_irq ? 32'h800 : 0);
      if (!arch.mcountinhibit[0]) arch.mcycle++;
    endfunction

    virtual function bit address_valid(input bit [31:0] address, input int unsigned size);
      if (address>=32'h20000000 && address<32'h20004000)
        return size<=32'h20004000-address;
      return super.address_valid(address,size);
    endfunction
    virtual function bit [7:0] get_byte(input bit [31:0] address);
      if (address>=32'h20000000 && address<32'h20004000)
        return shared_memory[address-32'h20000000];
      return super.get_byte(address);
    endfunction
    virtual function void put_byte(input bit [31:0] address, input bit [7:0] value);
      if (address>=32'h20000000 && address<32'h20004000)
        shared_memory[address-32'h20000000]=value;
      else super.put_byte(address,value);
    endfunction

    function bit pmp_allow(input bit [31:0] address, input int unsigned bytes,
        input bit write_access, execute_access, input bit [1:0] privilege);
      longint unsigned first, limit, low, high, pattern, span;
      int ones;
      bit permission;
      first=64'(address); limit=first+64'(bytes);
      if (bytes==0 || limit>64'h100000000) return 0;
      for (int i=0;i<16;i++) begin
        low=0; high=0; pattern=64'(arch.pmpaddr[i]);
        case (arch.pmpcfg[i][4:3])
          1: begin
            low=i==0 ? 0 : 64'(arch.pmpaddr[i-1])*4;
            high=pattern*4;
          end
          2: begin low=pattern*4; high=low+4; end
          3: begin
            ones=0;
            while (ones<32 && ((pattern>>ones)&1)!=0) ones++;
            span=64'd1<<(ones+3);
            low=(pattern*4)&~(span-1);
            high=low+span;
          end
          default: ;
        endcase
        if (low<high && first<high && limit>low) begin
          permission=privilege==3 && !arch.pmpcfg[i][7];
          if (!permission)
            permission=execute_access ? arch.pmpcfg[i][2] :
                       (write_access ? arch.pmpcfg[i][1] : arch.pmpcfg[i][0]);
          return first>=low && limit<=high && permission;
        end
      end
      return privilege==3;
    endfunction

    function bit [31:0] csr_read(input bit [11:0] number,
                                output bit implemented);
      bit [31:0] result;
      implemented=1; result=0;
      if (number>=12'h3a0 && number<=12'h3a3) begin
        for (int b=0;b<4;b++) result[8*b +: 8]=arch.pmpcfg[(int'(number)-928)*4+b];
      end else if (number>=12'h3b0 && number<=12'h3bf)
        result=arch.pmpaddr[int'(number)-944];
      else case(number)
        12'h300:result=arch.mstatus;
        12'h301:result=32'h40101104;
        12'h304:result=arch.mie;
        12'h305:result=arch.mtvec;
        12'h306:result=arch.mcounteren;
        12'h310:result=0;
        12'h320:result=arch.mcountinhibit;
        12'h340:result=arch.mscratch;
        12'h341:result=arch.mepc;
        12'h342:result=arch.mcause;
        12'h343:result=arch.mtval;
        12'h344:result=arch.mip;
        12'hb00,12'hc00:result=sampled_cycle[31:0];
        12'hb80,12'hc80:result=sampled_cycle[63:32];
        12'hb02,12'hc02:result=sampled_instret[31:0];
        12'hb82,12'hc82:result=sampled_instret[63:32];
        12'hc01:result=sampled_time[31:0];
        12'hc81:result=sampled_time[63:32];
        12'hf11,12'hf12,12'hf14,12'hf15:result=0;
        12'hf13:result=1;
        default:implemented=0;
      endcase
      return result;
    endfunction

    function void csr_write(input bit [11:0] number, input bit [31:0] value);
      int entry;
      if(number>=12'h3a0 && number<=12'h3a3) begin
        for (int b=0;b<4;b++) begin
          entry=(int'(number)-928)*4+b;
          if (!arch.pmpcfg[entry][7]) begin
            arch.pmpcfg[entry]=value[8*b +: 8]&8'h9f;
            if (!arch.pmpcfg[entry][0]) arch.pmpcfg[entry][1]=0;
          end
        end
      end else if(number>=12'h3b0 && number<=12'h3bf) begin
        entry=int'(number)-944;
        if (!arch.pmpcfg[entry][7] &&
            (entry==15 || !(arch.pmpcfg[entry+1][7] && arch.pmpcfg[entry+1][4:3]==1)))
          arch.pmpaddr[entry]=value&32'h3fffffff;
      end else case(number)
        12'h300:begin
          arch.mstatus=value&32'h00221888;
          if (value[12:11]!=3) arch.mstatus[12:11]=0;
        end
        12'h304:arch.mie=value&32'h888;
        12'h305:arch.mtvec=(value&32'hfffffffc)|(value[1:0]==1 ? 1 : 0);
        12'h306:arch.mcounteren=value&7;
        12'h320:arch.mcountinhibit=value&5;
        12'h340:arch.mscratch=value;
        12'h341:arch.mepc=value&32'hfffffffe;
        12'h342:arch.mcause=value;
        12'h343:arch.mtval=value;
        12'hb00:arch.mcycle={sampled_cycle[63:32],value};
        12'hb80:arch.mcycle={value,sampled_cycle[31:0]};
        12'hb02:arch.minstret={sampled_instret[63:32],value};
        12'hb82:arch.minstret={value,sampled_instret[31:0]};
        default: ; // Fixed WARL CSRs accept writes without changing state.
      endcase
    endfunction

    function bit interrupt_eligible();
      return ((arch.mie&arch.mip&32'h888)!=0) &&
             (arch.privilege!=3 || arch.mstatus[3]);
    endfunction

    function cpu01_retire_t enter_trap(input cpu01_retire_t event_data);
      cpu01_retire_t e;
      e=event_data;
      arch.mepc=e.pc&32'hfffffffe;
      arch.mcause=e.cause; arch.mtval=e.tval;
      arch.mstatus[12:11]=arch.privilege;
      arch.mstatus[7]=arch.mstatus[3]; arch.mstatus[3]=0;
      arch.privilege=3;
      e.next_pc=arch.mtvec&32'hfffffffc;
      if(e.cause[31] && arch.mtvec[1:0]==1)
        e.next_pc+=(e.cause&32'h7fffffff)*4;
      pc=e.next_pc; halted=0;
      if(e.cause[31]) interrupt_traps++; else sync_traps++;
      return e;
    endfunction

    function cpu01_retire_t interrupt_event();
      cpu01_retire_t e;
      bit [31:0] enabled;
      if(!interrupt_eligible()) $fatal(1,"Reference interrupt has no eligible cause");
      enabled=arch.mip&arch.mie;
      if(enabled==0) $fatal(1,"Empty reference interrupt mask");
      e='0; e.valid=1; e.order=order; e.pc=pc; e.trap=1;
      if(enabled[11]) e.cause=32'h8000000b;
      else if(enabled[3]) e.cause=32'h80000003;
      else e.cause=32'h80000007;
      return enter_trap(e);
    endfunction

    virtual function cpu01_retire_t step(input bit fetch_error=0, input bit data_error=0,
                                        input bit [31:0] fetch_tval=32'hffffffff);
      cpu01_retire_t e;
      bit [31:0] instruction, raw, source, old_value, new_value, address, immediate;
      bit [11:0] number;
      bit [1:0] operation, effective_privilege;
      bit legal, implemented, write_requested, denied, counter_write, inhibit_instret;
      int family, bytes, form;
      bit [31:0] actual_fetch_tval;
      instruction=expanded_at_pc(legal,family);
      if(legal && family>=int'(COMPRESSED_FAMILIES)) $fatal(1,"Invalid compressed family");
      inhibit_instret=arch.mcountinhibit[2];
      raw=get_word(pc);
      bytes=raw[1:0]==3 ? 4 : 2;
      if(bytes==2) raw={16'b0,raw[15:0]};
      actual_fetch_tval=fetch_tval;
      if(!pmp_allow(pc,2,0,1,arch.privilege)) begin
        fetch_error=1; actual_fetch_tval=pc; pmp_denials[0]++;
      end else if(bytes==4 && !pmp_allow(pc,4,0,1,arch.privilege)) begin
        fetch_error=1; actual_fetch_tval=pc+2; pmp_denials[0]++;
      end
      e='0; e.valid=1; e.order=order; e.pc=pc; e.next_pc=pc;
      e.insn=raw; counter_write=0;
      if(!fetch_error && legal && instruction[6:0]==7'h73 && instruction[14:12]!=0) begin
        number=instruction[31:20]; operation=instruction[13:12];
        source=instruction[14] ? {27'b0,instruction[19:15]} : regs[instruction[19:15]];
        write_requested=operation==1 || instruction[19:15]!=0;
        old_value=csr_read(number,implemented);
        denied=!implemented || operation==0 || arch.privilege<number[9:8] ||
               (write_requested && number[11:10]==3);
        if(arch.privilege==0 && number[11:8]==12)
          case(number[7:0])
            8'h00,8'h80:denied|=!arch.mcounteren[0];
            8'h01,8'h81:denied|=!arch.mcounteren[1];
            8'h02,8'h82:denied|=!arch.mcounteren[2];
            default:denied=1;
          endcase
        if(denied) begin e.trap=1; e.cause=2; e.tval=raw; end
        else begin
          case(operation)
            1:new_value=source;
            2:new_value=old_value|source;
            3:new_value=old_value&~source;
            default:new_value=old_value;
          endcase
          if(write_requested) begin
            csr_write(number,new_value);
            counter_write=number==12'hb02 || number==12'hb82;
          end
          if(instruction[11:7]!=0) begin
            e.rd_we=1; e.rd_addr=instruction[11:7]; e.rd_wdata=old_value;
            regs[instruction[11:7]]=old_value;
          end
          form=int'(operation)-1+(instruction[14] ? 3 : 0);
          if(form<0 || form>=6) $fatal(1,"Invalid CSR form");
          csr_form_hits[form]++;
          e.next_pc=pc+4; pc=e.next_pc; order++;
        end
      end else if(!fetch_error && legal && instruction==32'h30200073) begin
        if(arch.privilege!=3) begin e.trap=1; e.cause=2; e.tval=raw; end
        else begin
          e.next_pc=arch.mepc; pc=e.next_pc;
          arch.privilege=arch.mstatus[12:11];
          arch.mstatus[3]=arch.mstatus[7]; arch.mstatus[7]=1;
          arch.mstatus[12:11]=0;
          if(arch.privilege!=3) arch.mstatus[17]=0;
          order++; mret_hits++;
        end
      end else if(!fetch_error && legal && instruction==32'h10500073) begin
        if(arch.privilege!=3 && arch.mstatus[21]) begin e.trap=1; e.cause=2; e.tval=raw; end
        else begin e.next_pc=pc+4; pc=e.next_pc; order++; wfi_hits++; end
      end else begin
        if(instruction[6:0]==7'h03 || instruction[6:0]==7'h23) begin
          immediate=instruction[6:0]==7'h03 ?
                    {{20{instruction[31]}},instruction[31:20]} :
                    {{20{instruction[31]}},instruction[31:25],instruction[11:7]};
          address=regs[instruction[19:15]]+immediate;
          effective_privilege=arch.mstatus[17] ? arch.mstatus[12:11] : arch.privilege;
          if(instruction[13:12]<3 && !pmp_allow(address,1<<instruction[13:12],
              instruction[6:0]==7'h23,0,effective_privilege)) begin
            data_error=1; pmp_denials[instruction[6:0]==7'h23 ? 2 : 1]++;
          end
        end
        e=super.step(fetch_error,data_error,actual_fetch_tval);
        if(e.trap && e.cause==11 && arch.privilege==0) e.cause=8;
      end
      if(e.trap) return enter_trap(e);
      if(!inhibit_instret && !counter_write) arch.minstret++;
      return e;
    endfunction
  endclass
  /* verilator lint_on DECLFILENAME */
endpackage
