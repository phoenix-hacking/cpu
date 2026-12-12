"""Match retired supervisor instructions against the linked ELF and payload."""
from pathlib import Path
import bisect
import hashlib
import json
import os
import re
import struct
import subprocess
import sys

BASE=0xffffffff80000000
PHYS=0x80200000
IMAGE='guest/linux-obj/arch/riscv/boot/Image'
ELF='guest/linux-obj/vmlinux'
FW='guest/fw/platform/cpu15_lab_narrow/firmware/fw_payload.bin'
INPUTS=[IMAGE,ELF,FW,'guest/boot.dtb','board/sim/kernel',
        *['board/cpu15_boot_epoch_'+n+'.sv' for n in ('core','smp','soc')]]


def require(ok,what):
    if not ok:
        raise ValueError(what)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check(record):
    require(set(record['files'])==set(INPUTS) and all(re.fullmatch('[0-9a-f]{64}',v)
            for v in record['files'].values()),'missing software or simulator inputs')
    lines=record['observations']
    m=re.fullmatch(r'CPU15_SV39_PASS hart=([01]) cycles=(\d+) physical=(\d+) virtual_retired=(\d+) other_hart=(\d+)',lines[-1])
    require(m,'missing final supervisor checkpoint')
    hart,cycles,physical,virtual,peer=map(int,m.groups())
    require(physical>=128 and virtual==4096 and peer>=1000 and cycles<=8000000,'checkpoint thresholds')
    points=[('PHYSICAL',1),('PHYSICAL',128)]
    points += [('VIRTUAL',i) for i in [*range(1,17),*range(256,4097,256)]]
    previous=0
    for (stage,index),line,item in zip(points,lines[:-1],record['linked'],strict=True):
        m=re.fullmatch(r'CPU15_(\w+) hart=([01]) cycles=(\d+) pc=([0-9a-f]{16}) insn=([0-9a-f]{8}) count=(\d+)',line)
        require(m,'invalid retirement record')
        kind,h,t,pc,insn,n=m.groups()
        addr=int(pc,16)
        offset=addr-(PHYS if stage=='PHYSICAL' else BASE)
        require(stage==kind and int(h)==hart and int(n)==index and previous<=int(t)<=cycles,'order or owner')
        require(0<=offset<record['image_bytes'] and offset%2==0,'address range')
        require(index!=1 or stage!='PHYSICAL' or offset==0,'guest entry')
        require(item['offset']==offset and item['symbol'] and item['bytes']==item['elf_bytes'],'linked location')
        raw=bytes.fromhex(item['bytes'])
        require(len(raw)==(4 if raw[0]&3==3 else 2) and int.from_bytes(raw,'little')==int(insn,16),'retired encoding')
        previous=int(t)
    require(previous==cycles and len(set(it['offset'] for it in record['linked'][2:]))>=12,'checkpoint diversity')
    return dict(hart=hart,cycles=cycles,physical=physical,virtual=virtual,other_hart=peer,linked=len(points))


def collect(d):
    paths={name:d/name for name in INPUTS}
    nm=os.environ.get('CROSS_COMPILE','riscv64-linux-gnu-')+'nm'
    text=subprocess.check_output([nm,'-n',paths[ELF]],text=True)
    names={int(k,16):s for k,s in re.findall(r'^([a-f0-9]+) [tT] (\S+)$',text,re.M)}
    addresses=sorted(names)
    require(names[BASE]=='_start','unexpected Linux link address')
    img=paths[IMAGE].read_bytes()
    require(paths[FW].read_bytes()[0x200000:0x200000+len(img)]==img,'different embedded kernel')
    elf=paths[ELF].read_bytes()
    require(elf[:6]==b'\x7fELF\x02\x01' and struct.unpack_from('<H',elf,18)[0]==243,'expected RV64 ELF')
    ph=struct.unpack_from('<Q',elf,32)[0]
    size,num=struct.unpack_from('<HH',elf,54)
    segments=[]
    for i in range(num):
        kind,flags,filepos,va,_,length=struct.unpack_from('<IIQQQQ',elf,ph+size*i)
        if kind==1 and flags&1:
            segments.append((va,va+length,filepos))
    log=(d/'boot.log').read_text()
    require('%Fatal' not in log and '%Error' not in log and log.count('CPU15_SV39_PASS')==1,'failed boot')
    lines=re.findall(r'CPU15_(?:PHYSICAL|VIRTUAL|SV39_PASS) [^\n]+',log)
    linked=[]
    for line in lines[:-1]:
        pc=int(re.search(r'pc=(\w+)',line)[1],16)
        offset=pc-(PHYS if 'PHYSICAL' in line else BASE)
        va=BASE+offset
        length=4 if img[offset]&3==3 else 2
        pos,=[f+va-a for a,b,f in segments if a<=va and va+length<=b]
        symbol=addresses[bisect.bisect_right(addresses,va)-1]
        linked.append(dict(offset=offset,symbol=names[symbol]+'+'+hex(va-symbol),
                           bytes=img[offset:offset+length].hex(),elf_bytes=elf[pos:pos+length].hex()))
    record=dict(files={k:sha(v) for k,v in paths.items()},observations=lines,linked=linked,image_bytes=len(img))
    print(check(record))
    return record


if __name__=='__main__':
    directory=Path(sys.argv[1])
    data=collect(directory)
    (directory/'checkpoint.json').write_text(json.dumps(data,indent=2,sort_keys=True)+'\n')
