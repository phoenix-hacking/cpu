.option norvc
.option norelax
.globl _start
_start:
  csrr a0,mhartid
  bnez a0,park
  li t0,-1
  csrw pmpaddr0,t0
  csrw medeleg,t0
  li t0,15
  csrw pmpcfg0,t0
  li t0,0x800
  csrw mstatus,t0
  la t0,host
  csrw mepc,t0
  mret
park:
  wfi
  j park
host:
  li t0,0x8000100000080004
  csrw hgatp,t0
  li t0,0x400
  csrw hideleg,t0
  hfence.gvma
  hfence.vvma
  la t0,guest
  csrw sepc,t0
  li t0,0x180
  csrw hstatus,t0
  li t0,0x100
  csrs sstatus,t0
  sret
guest:
  la t0,isr
  csrw stvec,t0
  li t0,0x200
  csrw sie,t0
  li s0,0x80c00000
  li s1,0x123
  sd s1,0(s0)
  fence rw,rw
  li t0,0x23
  csrw sscratch,t0
  csrsi sstatus,2
wait_irq:
  wfi
  j wait_irq
isr:
  csrr t0,scause
  li t1,0x8000000000000009
  bne t0,t1,fail
  fence rw,rw
  ld t0,0(s0)
  li t1,0x456
  bne t0,t1,fail
  li t0,0x321
  csrw sscratch,t0
  j park
fail:
  li t0,0x666
  csrw sscratch,t0
  j park
