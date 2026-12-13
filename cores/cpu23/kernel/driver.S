# Linked at offsets from the pinned kernel _start. Replace two compressed
# prologue instructions with one JAL, replay them before returning. This
# early kernel driver runs in VS after start_kernel and before SMP release.
.option norelax
.option norvc
.globl _start
_start:
  j driver
.org 0x1c0000-0xe0588
driver:
  li t0,0xffffffff801d0000
  li t1,0x2371
  sd t1,0(t0)
  fence rw,rw
  li a7,0x09000023
  li a6,0
  ecall
  bnez a0,fail
  li t0,0xffffffff801d0000
  li t2,0x2345
wait_for_device:
  ld t1,16(t0)
  beqz t1,wait_for_device
  bne t1,t2,fail
  fence r,rw
  ld t1,0(t0)
  li t2,0x2372
  bne t1,t2,fail
  li t1,0x23
  sd t1,32(t0)
  fence rw,rw
  addi sp,sp,-144
  sd s6,80(sp)
  j _start+4
fail:
  li t0,0xe23
  csrw sscratch,t0
  wfi
  j fail
