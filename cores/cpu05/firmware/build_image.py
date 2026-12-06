#!/usr/bin/env python3
"""Reproducible encoder for the finite, readable supervisor_demo.S workload.

This is a deliberately small assembler for this file, not a general toolchain.
The hardware and architectural checking models are SystemVerilog.
"""
import hashlib,json,re,struct
from pathlib import Path
ROOT=Path(__file__).resolve().parent
BASE=0x80000000
CSR={'mstatus':0x300,'mie':0x304,'mtvec':0x305,'medeleg':0x302,'mcounteren':0x306,
     'mepc':0x341,'mcause':0x342,'mhartid':0xf14,'pmpcfg0':0x3a0,'pmpaddr0':0x3b0,
     'pmpaddr1':0x3b1,'satp':0x180,'stvec':0x105,'sepc':0x141,'scause':0x142,'sstatus':0x100}
def reg(s):
    n=int(s.strip().removeprefix('x')); assert 0<=n<32; return n
def it(imm,rs,f,rd,op=0x13): return ((imm&4095)<<20)|(rs<<15)|(f<<12)|(rd<<7)|op
def li(rd,value):
    value &= (1<<64)-1
    signed=value-(1<<64) if value>>63 else value
    if -2048<=signed<2048:return [it(signed,0,0,rd)]
    if value<1<<32:
        low=value&4095; low=low-4096 if low&2048 else low
        high=((value-low)>>12)&0xfffff
        result=[(high<<12)|(rd<<7)|0x37]
        if low:result.append(it(low,rd,0,rd))
        if value&(1<<31):result += [it(32,rd,1,rd),it(32,rd,5,rd)]
        return result
    data=value.to_bytes(8,'big').lstrip(b'\0')
    result=[it(data[0],0,0,rd)]
    for byte in data[1:]:
        result.append(it(8,rd,1,rd))
        if byte:result.append(it(byte,rd,0,rd))
    return result
def fdt():
    names=bytearray(); offsets={}; structure=bytearray()
    def word(x):return struct.pack('>I',x)
    def pad(x):return x+b'\0'*((-len(x))%4)
    def begin(name):structure.extend(word(1)+pad(name.encode()+b'\0'))
    def end():structure.extend(word(2))
    def prop(name,data):
        if name not in offsets: offsets[name]=len(names);names.extend(name.encode()+b'\0')
        structure.extend(word(3)+word(len(data))+word(offsets[name])+pad(data))
    def cells(*x):return b''.join(word(a) for a in x)
    def string(x):return x.encode()+b'\0'
    begin('');prop('#address-cells',cells(2));prop('#size-cells',cells(2));prop('compatible',string('cpu-curriculum,cpu05'));prop('model',string('CPU5 SystemVerilog application platform'))
    begin('chosen');prop('stdout-path',string('/soc/serial@10000000'));prop('bootargs',string('console=ttyS0 earlycon=sbi root=/dev/ram rdinit=/bin/sh'));end()
    begin('memory@80000000');prop('device_type',string('memory'));prop('reg',cells(0,0x80000000,0,0x08000000));end()
    begin('cpus');prop('#address-cells',cells(1));prop('#size-cells',cells(0));prop('timebase-frequency',cells(100000000))
    begin('cpu@0');prop('device_type',string('cpu'));prop('reg',cells(0));prop('status',string('okay'));prop('compatible',string('riscv'));prop('riscv,isa',string('rv64imafdc'));prop('mmu-type',string('riscv,sv39'))
    begin('interrupt-controller');prop('#interrupt-cells',cells(1));prop('interrupt-controller',b'');prop('compatible',string('riscv,cpu-intc'));prop('phandle',cells(1));end();end();end()
    begin('soc');prop('#address-cells',cells(2));prop('#size-cells',cells(2));prop('compatible',string('simple-bus'));prop('ranges',b'')
    begin('serial@10000000');prop('compatible',string('ns16550a'));prop('reg',cells(0,0x10000000,0,0x100));prop('clock-frequency',cells(1843200));prop('interrupt-parent',cells(2));prop('interrupts',cells(10));end()
    begin('clint@2000000');prop('compatible',string('riscv,clint0'));prop('reg',cells(0,0x02000000,0,0x10000));prop('interrupts-extended',cells(1,3,1,7));end()
    begin('plic@c000000');prop('compatible',string('riscv,plic0'));prop('reg',cells(0,0x0c000000,0,0x04000000));prop('#interrupt-cells',cells(1));prop('interrupt-controller',b'');prop('interrupts-extended',cells(1,11,1,9));prop('riscv,ndev',cells(31));prop('phandle',cells(2));end()
    end();end();structure.extend(word(9))
    reservation=struct.pack('>QQ',0x80000000,0x200000)+bytes(16)
    off_struct=40+len(reservation);off_strings=off_struct+len(structure);total=off_strings+len(names)
    return struct.pack('>10I',0xd00dfeed,total,off_struct,off_strings,40,17,16,0,len(names),len(structure))+reservation+structure+names
lines=[];labels={};offset=0
for raw in (ROOT/'supervisor_demo.S').read_text().splitlines():
    line=raw.split('#',1)[0].strip()
    if not line:continue
    if line.endswith(':'):labels[line[:-1]]=offset;continue
    if line.startswith('.org'):offset=int(line.split()[1],0);continue
    tokens=[x.strip() for x in re.split(r'[\s,]+',line)]
    count=8 if tokens[0]=='.quad' else 4*(len(li(reg(tokens[1]),int(tokens[2],0))) if tokens[0]=='li' else 1)
    lines.append((offset,line,tokens));offset+=count
image=bytearray(max(offset,0x10000));listing=[]
for pc,line,t in lines:
    op=t[0];values=[]
    if op=='.quad':image[pc:pc+8]=struct.pack('<Q',int(t[1],0));continue
    if op=='li':values=li(reg(t[1]),int(t[2],0))
    elif op in ('addi','andi','slli','srli'):values=[it(int(t[3],0),reg(t[2]),{'addi':0,'andi':7,'slli':1,'srli':5}[op],reg(t[1]))]
    elif op in ('ld','lw','lbu','sd','sw','sb'):
        m=re.fullmatch(r'(-?(?:0x[0-9a-f]+|[0-9]+))\((x[0-9]+)\)',t[2]);assert m,line
        imm=int(m[1],0);base=reg(m[2]);r=reg(t[1]);f={'ld':3,'lw':2,'lbu':4,'sd':3,'sw':2,'sb':0}[op]
        values=[it(imm,base,f,r,3)] if op in ('ld','lw','lbu') else [((imm&0xfe0)<<20)|(r<<20)|(base<<15)|(f<<12)|((imm&31)<<7)|0x23]
    elif op in ('csrw','csrr','csrrs'):
        if op=='csrw':values=[(CSR[t[1]]<<20)|(reg(t[2])<<15)|(1<<12)|0x73]
        elif op=='csrr':values=[(CSR[t[2]]<<20)|(2<<12)|(reg(t[1])<<7)|0x73]
        else:values=[(CSR[t[2]]<<20)|(reg(t[3])<<15)|(2<<12)|(reg(t[1])<<7)|0x73]
    elif op in ('beq','bne','blt'):
        d=labels[t[3]]-pc;assert -4096<=d<4096 and d%2==0
        values=[(((d>>12)&1)<<31)|(((d>>5)&63)<<25)|(reg(t[2])<<20)|(reg(t[1])<<15)|({'beq':0,'bne':1,'blt':4}[op]<<12)|(((d>>1)&15)<<8)|(((d>>11)&1)<<7)|0x63]
    elif op=='jal':
        d=labels[t[2]]-pc;assert -(1<<20)<=d<(1<<20) and d%2==0
        values=[(((d>>20)&1)<<31)|(((d>>1)&1023)<<21)|(((d>>11)&1)<<20)|(((d>>12)&255)<<12)|(reg(t[1])<<7)|0x6f]
    else:values=[{'mret':0x30200073,'sret':0x10200073,'wfi':0x10500073,'sfence.vma':0x12000073,'ecall':0x73}[op]]
    for i,value in enumerate(values):
        address=pc+4*i;image[address:address+4]=struct.pack('<I',value);listing.append({'pc':hex(BASE+address),'instruction':f'{value:08x}','source':line})
dtb=fdt();image[0x10000:0x10000+len(dtb)]=dtb
(ROOT/'supervisor_demo.hex').write_text('\n'.join(f'{b:02x}' for b in image)+'\n')
(ROOT/'cpu05.dtb').write_bytes(dtb)
(ROOT/'supervisor_demo.json').write_text(json.dumps({'format':'little-endian RV64 bytes','base_address':hex(BASE),'entry':hex(BASE),'dtb_address':'0x80010000','bytes':len(image),'instruction_count':len(listing),'image_sha256':hashlib.sha256(image).hexdigest(),'source_sha256':hashlib.sha256((ROOT/'supervisor_demo.S').read_bytes()).hexdigest(),'dtb_sha256':hashlib.sha256(dtb).hexdigest(),'labels':{k:hex(BASE+v) for k,v in labels.items()},'listing':listing},indent=2)+'\n')
print(f'CPU5 firmware: {len(listing)} instructions, {len(image)} bytes, SHA256 {hashlib.sha256(image).hexdigest()}')
