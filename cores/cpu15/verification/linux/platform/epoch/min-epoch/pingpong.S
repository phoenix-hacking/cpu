  .section .text
  .globl _start
  .option norvc
_start:
  li s0, 0x80002000
  li s1, 1
  li s2, 33
  bnez a0, secondary
primary_round:
  slli t1, s1, 5
  xori t1, t1, 0x521
  sd t1, 16(s0)
  fence rw, rw
  sd s1, 0(s0)
primary_wait:
  ld t0, 8(s0)
  bne t0, s1, primary_wait
  fence rw, rw
  ld t0, 24(s0)
  xori t1, t1, 0x6a3
#ifdef BAD_SIGNATURE
  xori t1, t1, 1
#endif
  bne t0, t1, failed
  addi s1,s1,1
  bne s1,s2,primary_round
  lla t1, ok
  j print
secondary:
  ld t0, 0(s0)
  bne t0, s1, secondary
  fence rw, rw
  ld t0, 16(s0)
  slli t1, s1, 5
  xori t1, t1, 0x521
  bne t0, t1, failed
  xori t1, t1, 0x6a3
  sd t1,24(s0)
  fence rw, rw
  sd s1,8(s0)
  addi s1,s1,1
  bne s1,s2,secondary
park:
  wfi
  j park
failed:
  lla t1, bad
print:
  li t0, 0x10000000
next:
  lbu t2, 0(t1)
  beqz t2, park
ready:
  lbu t3,5(t0)
  andi t3,t3,32
  beqz t3,ready
  sb t2,0(t0)
  addi t1,t1,1
  j next
ok: .asciz "CPU15_MIN_EPOCH_OK\n"
bad: .asciz "CPU15_MIN_EPOCH_BAD\n"
