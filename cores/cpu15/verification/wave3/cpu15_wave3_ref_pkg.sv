`timescale 1ns/1ps
// Independent instruction/dependency and temporary-byte oracle. It does not
// invoke the DUT decoder, poison datapath, temporary store or address helpers.
package cpu15_wave3_ref_pkg;
  typedef struct packed {
    logic[63:0] pc,next_pc,a,b,value,address,store_data;
    logic[31:0] insn;
    logic[4:0] rd;
    logic[2:0] kind;
    bit supported,rd_write,poison,source0_used,source1_used;
    bit source0_poison,source1_poison,address_poison,data_poison;
    bit branch_taken,branch_suppressed,prefetched;
    bit temporary_store,temporary_reject,temporary_eviction;
    logic[7:0] mask,forward_mask,poison_mask,miss_mask;
    logic[63:0] ancestors;
    logic[31:0] depth;
  } shadow_event_t;

  class cpu15_runahead_shadow;
    bit[63:0] values[32],ancestors[32],pc;
    int depth[32];
    byte unsigned byte_value[longint unsigned];
    bit[63:0] byte_ancestors[longint unsigned];
    bit slot_valid[4];
    bit[63:0] slot_word[4];
    bit eviction_seen;
    int next_missing,accepted;

    function void reset(input bit[63:0] committed[32],input bit[63:0] start_pc,
                        input int trigger_rd);
      for(int r=0;r<32;r++)begin values[r]=committed[r];ancestors[r]=0;depth[r]=0;end
      if(trigger_rd!=0)begin values[trigger_rd]=0;ancestors[trigger_rd]=1;end
      values[0]=0;ancestors[0]=0;pc=start_pc;eviction_seen=0;accepted=0;next_missing=1;
      byte_value.delete();byte_ancestors.delete();
      for(int n=0;n<4;n++)begin slot_valid[n]=0;slot_word[n]=0;end
    endfunction

    function bit cacheable(input bit[63:0] address,input int count);
      return address>=64'h8000_0000&&address+64'(count)>address&&
        address+64'(count)<=64'h1_0000_0000;
    endfunction

    function shadow_event_t step(input bit[31:0] instruction);
      shadow_event_t e;
      bit[63:0] immediate,load_value,new_ancestors;
      bit is_load,is_store,is_branch,is_jump,is_alu;
      int r0,r1,destination,bytes,operation,opcode,function3;
      int source_depth,slot;
      bit[63:0] address,old_word,word;
      e='0;e.supported=1;e.pc=pc;e.next_pc=pc+4;e.insn=instruction;
      r0=int'(instruction[19:15]);r1=int'(instruction[24:20]);destination=int'(instruction[11:7]);
      opcode=int'(instruction[6:0]);function3=int'(instruction[14:12]);
      e.rd=5'(destination);immediate=0;bytes=0;operation=0;
      is_load=opcode==3;is_store=opcode==35;is_branch=opcode==99;is_jump=opcode==111;
      is_alu=opcode==19||opcode==51||opcode==55||opcode==23;
      if(is_load||opcode==19)immediate=64'($signed(instruction[31:20]));
      if(is_store)immediate=64'($signed({instruction[31:25],instruction[11:7]}));
      if(is_branch)immediate=64'($signed({instruction[31],instruction[7],instruction[30:25],instruction[11:8],1'b0}));
      if(is_jump)immediate=64'($signed({instruction[31],instruction[19:12],instruction[20],instruction[30:21],1'b0}));
      e.source0_used=is_load||is_store||is_branch||opcode==19||opcode==51;
      e.source1_used=is_store||is_branch||opcode==51;
      e.a=e.source0_used?values[r0]:0;e.b=e.source1_used?values[r1]:immediate;
      e.source0_poison=e.source0_used&&ancestors[r0]!=0;
      e.source1_poison=e.source1_used&&ancestors[r1]!=0;
      new_ancestors=(e.source0_used?ancestors[r0]:0)|(e.source1_used?ancestors[r1]:0);
      source_depth=e.source0_used?depth[r0]:0;
      if(e.source1_used&&depth[r1]>source_depth)source_depth=depth[r1];
      e.rd_write=(is_alu||is_load||is_jump)&&destination!=0;
      e.ancestors=new_ancestors;e.depth=32'(source_depth+((new_ancestors!=0)?1:0));
      if(is_alu)begin
        e.kind=0;
        if(opcode==55||opcode==23)begin
          e.value=64'($signed({instruction[31:12],12'b0}));
          if(opcode==23)e.value+=pc;
        end else begin
          operation=function3;
          if((operation!=0&&operation!=4)||(opcode==51&&instruction[31:25]!=0))e.supported=0;
          e.value=operation==4?(e.a^e.b):(e.a+e.b);
        end
        e.poison=e.ancestors!=0;if(e.poison)e.value=0;
      end else if(is_branch)begin
        e.kind=1;e.rd_write=0;e.branch_suppressed=new_ancestors!=0;
        if(function3!=0&&function3!=1)e.supported=0;
        if(!e.branch_suppressed)begin
          e.branch_taken=function3==0?(e.a==e.b):(e.a!=e.b);
          if(e.branch_taken)e.next_pc=pc+immediate;
        end
        e.poison=new_ancestors!=0;
      end else if(is_jump)begin
        e.kind=4;e.next_pc=pc+immediate;e.value=pc+4;e.ancestors=0;e.depth=0;
      end else if(is_load||is_store)begin
        e.kind=is_load?3'd2:3'd3;
        bytes=1<<(function3&3);
        if((is_load&&function3==7)||(is_store&&function3>3))e.supported=0;
        e.address_poison=e.source0_poison;
        e.address=e.address_poison?0:e.a+immediate;
        e.mask=8'((1<<bytes)-1);
        if(is_store)begin
          e.poison=e.source0_poison||e.source1_poison;
          e.store_data=e.source1_poison?0:e.b;e.data_poison=e.source1_poison;
          e.temporary_store=!e.address_poison&&cacheable(e.address,bytes);
          e.temporary_reject=!e.temporary_store;
          if(e.temporary_store)begin
            for(int b=0;b<bytes;b++)begin
              address=e.address+64'(b);word=address>>3;slot=int'(word&3);
              if(!slot_valid[slot]||slot_word[slot]!=word)begin
                if(slot_valid[slot])begin
                  e.temporary_eviction=1;old_word=slot_word[slot];
                  for(int old_byte=0;old_byte<8;old_byte++)begin
                    byte_value.delete((old_word<<3)+64'(old_byte));
                    byte_ancestors.delete((old_word<<3)+64'(old_byte));
                  end
                end
                slot_valid[slot]=1;slot_word[slot]=word;
              end
              byte_value[address]=e.store_data[8*b+:8];byte_ancestors[address]=ancestors[r1];
            end
            if(e.temporary_eviction)eviction_seen=1;
          end
        end else begin
          load_value=0;e.ancestors=ancestors[r0];
          if(!e.address_poison&&cacheable(e.address,bytes))begin
            for(int b=0;b<bytes;b++)begin
              address=e.address+64'(b);
              if(byte_value.exists(address))begin
                if(byte_ancestors[address]!=0)begin
                  e.poison_mask[b]=1;e.ancestors|=byte_ancestors[address];
                end else begin e.forward_mask[b]=1;load_value[8*b+:8]=byte_value[address];end
              end else e.miss_mask[b]=1;
            end
          end
          e.poison=e.address_poison||e.forward_mask!=e.mask;
          if(e.poison)begin
            if(e.ancestors==0)begin
              e.ancestors=64'b1<<next_missing;
              next_missing=(next_missing==63)?1:next_missing+1;
            end
            e.value=0;
          end else begin
            e.value=load_value;
            if(function3<4)begin
              case(bytes)
                1:e.value=64'($signed(load_value[7:0]));
                2:e.value=64'($signed(load_value[15:0]));
                4:e.value=64'($signed(load_value[31:0]));
                default:e.value=load_value;
              endcase
            end
          end
          e.prefetched=!e.address_poison&&cacheable(e.address,bytes)&&
            e.forward_mask==0&&e.poison_mask==0&&!eviction_seen;
          e.depth=32'(e.poison?source_depth+1:0);
        end
      end else e.supported=0;
      if(e.supported)begin
        if(e.rd_write)begin values[destination]=e.value;ancestors[destination]=e.ancestors;depth[destination]=int'(e.depth);end
        values[0]=0;ancestors[0]=0;depth[0]=0;pc=e.next_pc;accepted++;
      end
      return e;
    endfunction
  endclass
endpackage
