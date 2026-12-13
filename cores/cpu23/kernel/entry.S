# M boot grants RAM and delegates synchronous traps. HS sets the guest
# root, exercises a VS ecall and handles a guest-page fault before Linux.
.option norvc
.option norelax
.globl _start
_start:
  csrr a0,mhartid
  li a1,0x80e00000
  li t0,-1
  csrw pmpaddr0,t0
  csrw medeleg,t0
  li t0,15
  csrw pmpcfg0,t0
  li t0,32
  csrw mideleg,t0
  li t0,0xe00
  csrw mstatus,t0
.ifdef PAIRED
  # Secondary harts use the common low HS entry. The boot hart
  # starts an independent early Linux image in host-only RAM.
  bnez a0,secondary
  li t0,0x80a00000
  csrw mepc,t0
  mret
secondary:
.endif
  la t0,host
  csrw mepc,t0
  mret
host:
  la t0,exit_vs
  csrw stvec,t0
  li t0,0x8000100000080004
  csrw hgatp,t0
  li t0,-1
  csrw hedeleg,t0
  hfence.gvma
  hfence.vvma
  la t0,guest
  csrw sepc,t0
enter:
  li t0,0x180
  csrw hstatus,t0
  li t0,0x100
  csrs sstatus,t0
  sret
guest:
.ifdef PAIRED
  li t1,0x80a00000
.else
  li t1,0x40000000
.endif
  ld t2,0(t1)
  mv s0,a0
  mv s1,a1
  li a7,0x10
  li a6,0
  ecall
  li t0,2
  bnez a0,fail
  bne a1,t0,fail
  mv a0,s0
  mv a1,s1
  li t0,0x80200000
  jr t0
exit_vs:
  csrr t1,scause
  li t2,21
  beq t1,t2,resume
  li t2,10
  bne t1,t2,fail
  li t2,0x09000023
  beq a7,t2,submit
  li t2,0x10
  bne a7,t2,fail
  bnez a6,fail
  # SBI BASE get_spec_version. Leave a0/a1 ready for Linux on return.
  li a0,0
  li a1,2
resume:
  csrr t0,sepc
  addi t0,t0,4
  csrw sepc,t0
  j enter
submit:
  # Experimental SBI call. The sole device queue has one fixed shared
  # buffer. The device samples the physical doorbell on a coherent write.
  bnez a6,fail
  fence rw,rw
  li t0,0x80014000
  li t1,0x23
  sd t1,0(t0)
  fence rw,rw
  li a0,0
  li a1,0
  j resume
fail:
  wfi
  j fail
