# Eight harts, paired across opposite domains. No boot services.
.option norvc
.option norelax
.global _start
_start:
  csrr a0,mhartid
  li t0,1
  slli t0,t0,31
  li t1,1
  li t2,4096
  add t2,t0,t2
  amoadd.d.aqrl a1,t1,(t2)
  addi t2,t2,16
1:
  lr.d.aq t3,(t2)
  addi t3,t3,1
  sc.d.rl a2,t3,(t2)
  bnez a2,1b
  sc.d a3,t3,(t2)
  addi t2,t2,12
  amoadd.w.aqrl a4,t1,(t2)
  # Separate cache lines per sibling at the home of each hart.
  li s0,8192
  add s0,t0,s0
  srli t3,a0,1
  slli t3,t3,22
  add s0,s0,t3
  andi t3,a0,1
  slli t3,t3,6
  add s0,s0,t3
  li t3,0x800000
  xor s1,s0,t3
  # Store buffering with full fences on both sides.
  sd t1,0(s0)
  fence rw,rw
  ld a5,0(s1)
  # Release a flag after publishing a payload. Read the paired hart's
  # payload only after observing its flag via an acquire operation.
  addi t3,a0,256
  sd t3,16(s0)
  addi s0,s0,32
  amoswap.d.rl s2,t1,(s0)
  addi t2,s1,32
2:
  amoadd.d.aq s3,zero,(t2)
  beqz s3,2b
  ld a6,16(s1)
  fence rw,rw
  wfi
