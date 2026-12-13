# Entered via cpu22_primary in the HS copy of the kernel. The kernel
# image is position-independent during early bring-up. Leave HS satp
# intact across VS entry so every guest exit returns to this kernel.
.option norvc
.option norelax
.globl _start
_start:
  j launch
.org 0x1c0000-0xe0588
launch:
  la t0,vm_exit
  csrw stvec,t0
  li t0,0x8000100000080004
  csrw hgatp,t0
  li t0,-1
  csrw hedeleg,t0
  hfence.gvma
  hfence.vvma
  li a0,0
  li a1,0x80e00000
  li t0,0x800000b0
  csrw sepc,t0
enter_vs:
  li t0,0x180
  csrw hstatus,t0
  # Linux cleared host VS in head.S. Guest vector use requires both banks enabled.
  li t0,0x700
  csrs sstatus,t0
  sret
vm_exit:
  csrr t1,scause
  li t2,21
  bne t1,t2,check_sbi
  csrr t1,stval
  li t2,0x80a00000
  bne t1,t2,fail
  j resume
check_sbi:
  li t2,10
  bne t1,t2,fail
  bnez a6,fail
  li t2,0x09000023
  beq a7,t2,ring
  li t2,0x10
  bne a7,t2,fail
  li a0,0
  li a1,2
  j resume
ring:
  fence rw,rw
  li t0,0xffffffff801f0000
  li t1,0x23
  sd t1,0(t0)
  fence rw,rw
  li a0,0
  li a1,0
resume:
  csrr t0,sepc
  addi t0,t0,4
  csrw sepc,t0
  j enter_vs
fail:
  wfi
  j fail
