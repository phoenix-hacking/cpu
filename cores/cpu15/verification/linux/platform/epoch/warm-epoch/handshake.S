.section .text
.globl _start
.option norvc
_start:
  li s0,0x80002000
  bnez a0,secondary
  ld t0,0(s0)
  bnez t0,restarted
  li t0,0x1357
  sd t0,8(s0)
  fence rw,rw
  li t0,1
  sd t0,0(s0)
prewarm:
  li t2,0x10000000
  lbu t0,5(t2)
  j prewarm
restarted:
  li t1,1
  bne t0,t1,bad
  ld t0,8(s0)
  li t1,0x1357
  bne t0,t1,bad
  li t0,2
  sd t0,0(s0)
  fence rw,rw
wait_ack:
  ld t0,16(s0)
  beqz t0,wait_ack
  li t1,0xeca8
#ifdef BAD_SIGNATURE
  xori t1,t1,1
#endif
  bne t0,t1,bad
  lla t1,msg_ok
  j print
secondary:
  ld t0,0(s0)
  li t1,2
  bne t0,t1,secondary
  fence rw,rw
  ld t0,8(s0)
  li t1,0x1357
  bne t0,t1,bad
  xori t0,t0,-1
  slli t0,t0,48
  srli t0,t0,48
  sd t0,16(s0)
park:
  wfi
  j park
bad:
  lla t1,msg_bad
print:
  li t0,0x10000000
next:
  lbu t2,0(t1)
  beqz t2,park
ready:
  lbu t3,5(t0)
  andi t3,t3,32
  beqz t3,ready
  sb t2,0(t0)
  addi t1,t1,1
  j next
msg_ok: .asciz "CPU15_WARM_EPOCH_OK\n"
msg_bad: .asciz "CPU15_WARM_EPOCH_BAD\n"
