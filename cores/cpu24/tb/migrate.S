# Eight tasks swap physical harts across the big/little boundary. Each task
# has a live scalar, FP, vector, and control context. Publish with release.
.option norvc
.option norelax
.global _start
_start:
  csrr a0,mhartid
  li t0,0x6600
  csrs mstatus,t0
  li s0,0x80020000
  slli t0,a0,8
  add s0,s0,t0
  xori s1,s0,1024
  # CPU dirty data for DMA. Hart 0 supplies A, hart 4 supplies B.
  li t0,0x04030201
  li t1,0x01010101
  mul t1,t1,a0
  add t0,t0,t1
  sw t0,0(s0)
  addi s2,a0,37
  fmv.d.x f17,s2
  csrw fcsr,s2
  csrw vcsr,a0
  vsetivli t1,4,e64,m1,tu,mu
  addi a1,s0,32
  sd a0,0(a1)
  sd a0,8(a1)
  sd a0,16(a1)
  sd a0,24(a1)
  vle64.v v8,(a1)
  vadd.vi v8,v8,3
  li t0,1
  csrw vstart,t0
  # Scheduler saves live state and the continuation address.
  sd s2,8(s0)
  fsd f17,16(s0)
  csrr t0,vstart
  sd t0,24(s0)
  csrw vstart,zero
  vse64.v v8,(a1)
  csrr t0,vcsr
  sd t0,64(s0)
  csrr t0,fcsr
  sd t0,72(s0)
  lla t0,continue_task
  sd t0,80(s0)
  addi t0,s0,96
  li t1,1
  amoswap.d.rl zero,t1,(t0)
  addi t0,s1,96
1:
  amoadd.d.aq t2,zero,(t0)
  beqz t2,1b
  ld s2,8(s1)
  fld f17,16(s1)
  addi a1,s1,32
  vle64.v v8,(a1)
  ld t0,64(s1)
  csrw vcsr,t0
  ld t0,72(s1)
  csrw fcsr,t0
  ld t0,24(s1)
  csrw vstart,t0
  ld t0,80(s1)
  jr t0
continue_task:
  xori s3,a0,4
  addi t1,s3,37
  bne s2,t1,fail
  fmv.x.d t0,f17
  bne t0,t1,fail
  csrr t0,fcsr
  bne t0,t1,fail
  csrr t0,vcsr
  bne t0,s3,fail
  vadd.vi v8,v8,5
  addi t0,s0,128
  vse64.v v8,(t0)
  fence rw,rw
  ld t1,0(t0)
  addi t2,s3,3
  bne t1,t2,fail
  addi t2,t2,5
  ld t1,8(t0)
  bne t1,t2,fail
  ld t1,16(t0)
  bne t1,t2,fail
  ld t1,24(t0)
  bne t1,t2,fail
  bnez a0,success
  # Poll the final output, then acquire the previous three writes.
  li t0,0x80021000
2:
  lw t1,12(t0)
  beqz t1,2b
  fence r,r
  li t2,50
  bne t1,t2,fail
  lw t1,0(t0)
  li t2,19
  bne t1,t2,fail
  lw t1,4(t0)
  li t2,22
  bne t1,t2,fail
  lw t1,8(t0)
  li t2,43
  bne t1,t2,fail
success:
  addi t0,s3,256
  csrw sscratch,t0
  wfi
fail:
  ebreak
