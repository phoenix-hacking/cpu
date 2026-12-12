"""Use the existing independent runahead byte oracle for a new CPU15 core program."""
from hashlib import sha256
from pathlib import Path
import sys
parent,out=[Path(x).resolve() for x in sys.argv[1:]]
p=parent/'cpu15_cache_pollution_tb.sv'
assert sha256(p.read_bytes()).hexdigest()=='42cf7960dc7244a36df9fd4c9cb8f34b339787b190a96eb27bdd5702f194063e'
s=p.read_text()
def e(old,new):
 global s
 if s.count(old)!=1: raise ValueError(old)
 s=s.replace(old,new,1)
e('module cpu15_cache_pollution_tb #(', 'module cpu15_temp_byte_integrated_tb #(')
e('  int victim_lower, wrong_path_lower;', '''  int victim_lower, wrong_path_lower, known_load, mixed_load, evicted_load, temporary_evictions, poisoned_writes;
  int byte_masks[4];
  cpu15_runahead_shadow temp_model;''')
e("      emit(32'h00029663,body); // bne x5,x0,+12: architectural path skips B\n      emit(ld(840,10,9),body); // exploratory path, only when poison suppresses branch\n      emit(32'h00100073,body); // stop explorer, not on architectural path",'''      emit(32'h02029663,body); // bne x5,x0,+44: real architecture skips all temporary actions
      emit(sd(1024,4,10),body);
      emit((sd(1025,4,10)&~32'h7000),body); // SB x4 at offset 1
      emit((sd(1026,4,10)&~32'h7000)|32'h1000,body); // SH x4 at offset 2
      emit((sd(1028,4,10)&~32'h7000)|32'h2000,body); // SW x4 at offset 4
      emit((ld(1024,10,11)&~32'h7000)|32'h5000,body); // LHU -> known 0x0303
      emit((sd(1025,5,10)&~32'h7000),body); // poison replaces known byte at offset 1
      emit((ld(1024,10,12)&~32'h7000)|32'h5000,body); // LHU mixed known/poison
      emit(sd(1056,4,10),body); // direct-mapped temporary word replacement
      emit((ld(1024,10,13)&~32'h7000)|32'h4000,body); // LBU after eviction
      emit(32'h00100073,body); // stop explorer''')
e('      checkpoint_live=1;saved_checkpoint=checkpoint_image;', '''      checkpoint_live=1;saved_checkpoint=checkpoint_image;
      temp_model=new();temp_model.reset(model.x,LOAD_PC+4,5);''')
e('    if(runahead_pseudo.valid)pseudos++;', '''    if(runahead_pseudo.valid)begin
      shadow_event_t ev;
      logic [31:0] insn;
      check(checkpoint_live,"CPU15_TEMP_BYTE_CHECKPOINT","pseudo action without architectural checkpoint");
      insn=32'(image.read(temp_model.pc,4));ev=temp_model.step(insn);
      check(ev.supported&&runahead_pseudo.pc==ev.pc&&runahead_pseudo.insn==insn&&
        runahead_pseudo.next_pc==ev.next_pc&&runahead_pseudo.kind==ev.kind&&runahead_pseudo.poison==ev.poison&&
        runahead_pseudo.rd_write==ev.rd_write,"CPU15_TEMP_BYTE_DECODE","exploratory event differs from independent decoding");
      if(ev.rd_write)check(runahead_pseudo.rd==ev.rd&&runahead_pseudo.value==ev.value,
        "CPU15_TEMP_BYTE_RESULT","temporary result differs from independent byte oracle");
      if(ev.kind==RA_STORE)begin
        check(runahead_pseudo.address==ev.address&&runahead_pseudo.address_poison==ev.address_poison&&
          runahead_pseudo.mask==ev.mask&&runahead_pseudo.store_data==ev.store_data&&
          runahead_pseudo.data_poison==ev.data_poison&&runahead_pseudo.temporary_store==ev.temporary_store&&
          runahead_pseudo.temporary_reject==ev.temporary_reject&&runahead_pseudo.temporary_eviction==ev.temporary_eviction,
          "CPU15_TEMP_BYTE_STORE","temporary store bytes, poison or eviction mismatch");
        case(ev.mask)
          8'h01:byte_masks[0]++;
          8'h03:byte_masks[1]++;
          8'h0f:byte_masks[2]++;
          8'hff:byte_masks[3]++;
          default:$fatal(1,"CPU15_TEMP_BYTE_UNEXPECTED_MASK");
        endcase
        if(ev.temporary_eviction)temporary_evictions++;
        if(ev.data_poison)poisoned_writes++;
      end
      if(ev.kind==RA_LOAD)begin
        check(runahead_pseudo.address==ev.address&&runahead_pseudo.mask==ev.mask&&
          runahead_pseudo.forward_mask==ev.forward_mask&&runahead_pseudo.poison_mask==ev.poison_mask&&
          runahead_pseudo.miss_mask==ev.miss_mask&&runahead_pseudo.prefetched==ev.prefetched,
          "CPU15_TEMP_BYTE_MASKS","temporary load forwarding, poison or missing-byte mask mismatch");
        if(ev.rd==11&&ev.value==64'h0303&&ev.forward_mask==3)known_load++;
        if(ev.rd==12&&ev.forward_mask==1&&ev.poison_mask==2&&ev.poison)mixed_load++;
        if(ev.rd==13&&ev.miss_mask==1&&ev.poison&&!ev.prefetched)evicted_load++;
      end
      pseudos++;
    end''')
e('physical_writes=0;victim_lower=0;wrong_path_lower=0;',
 'physical_writes=0;victim_lower=0;wrong_path_lower=0;known_load=0;mixed_load=0;evicted_load=0;temporary_evictions=0;poisoned_writes=0;foreach(byte_masks[i])byte_masks[i]=0;')
start=s.index('    $display("CPU15_POLLUTION_OBS ')
end=s.index('    completed_cases++;',start)
s=s[:start]+'''    check(memory.fabric.model_word(TEMP)==model.memory.read(TEMP,8)&&
      memory.fabric.model_word(TEMP+32)==model.memory.read(TEMP+32,8)&&physical_writes==1,
      "CPU15_TEMP_BYTE_NONVISIBILITY","temporary store reached coherent memory");
    $display("CPU15_TEMP_BYTE_OBS variant=%0d pseudo=%0d byte=%0d half=%0d word=%0d double=%0d known=%0d mixed=%0d evicted=%0d evictions=%0d poisoned_stores=%0d data_prefetch=%0d",
      variant,pseudos,byte_masks[0],byte_masks[1],byte_masks[2],byte_masks[3],known_load,mixed_load,evicted_load,temporary_evictions,poisoned_writes,prefetches);
    if(external_runahead)
      check(pseudos==10&&byte_masks[0]==2&&byte_masks[1]==1&&byte_masks[2]==1&&byte_masks[3]==2&&
        known_load==1&&mixed_load==1&&evicted_load==1&&temporary_evictions==1&&poisoned_writes==1&&prefetches==0,
        "CPU15_TEMP_BYTE_EXPOSURE","missing actual partial forwarding, poison replacement or temporary eviction");
    else
      check(pseudos==0&&prefetches==0,"CPU15_TEMP_BYTE_DISABLED","disabled runahead executed temporary operations");
'''+s[end:]
out.mkdir(exist_ok=True)
new=out/'cpu15_temp_byte_integrated_tb.sv';new.write_text(s)
files=(parent/'sources.f').read_text().splitlines()
(out/'sources.f').write_text('\n'.join(files[:-1]+[str(new)])+'\n')
