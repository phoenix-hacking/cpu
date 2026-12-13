# Every architected data register is live. Save via a scratch CSR so that
# x31 is an ordinary task register. Context frames occupy disjoint pages.
.option norvc
.option norelax
.global _start
.macro snapshot
  csrrw x31,mscratch,x31
  .irp i,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30
    sd x\i,(8*\i)(x31)
  .endr
  csrr t0,mscratch
  sd t0,248(x31)
  .irp i,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    fsd f\i,(256+8*\i)(x31)
  .endr
  csrr t0,vstart
  sd t0,1536(x31)
  csrr t0,vcsr
  sd t0,1544(x31)
  csrr t0,fcsr
  sd t0,1552(x31)
  csrr t0,vl
  sd t0,1560(x31)
  csrr t0,vtype
  sd t0,1568(x31)
  csrw vstart,zero
  addi t0,x31,512
  .irp i,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    vse64.v v\i,(t0)
    addi t0,t0,32
  .endr
.endm
_start:
  csrr a0,mhartid
  li t0,0x6600
  csrs mstatus,t0
  li s0,0x80040000
  slli t0,a0,12
  add s0,s0,t0
  csrw mscratch,s0
  li t0,64
  add t0,t0,a0
  csrw fcsr,t0
  csrw vcsr,a0
  vsetivli t0,4,e64,m1,tu,mu
  addi t0,s0,1664
  .irp j,0,1,2,3
    li t1,\j
    sd t1,(8*\j)(t0)
  .endr
  vle64.v v0,(t0)
  slli t0,a0,8
  addi t0,t0,1024
  .irp i,31,30,29,28,27,26,25,24,23,22,21,20,19,18,17,16,15,14,13,12,11,10,9,8,7,6,5,4,3,2,1,0
    addi t1,t0,(4*\i)
    vadd.vx v\i,v0,t1
    addi t1,t0,(128+\i)
    fmv.d.x f\i,t1
  .endr
  li t1,1
  csrw vstart,t1
  mv x31,t0
  .irp i,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    addi x\i,x31,\i
  .endr
  snapshot
  addi t0,x31,1600
  li t1,1
  amoswap.d.rl zero,t1,(t0)
  li t1,16384
  xor x31,x31,t1
  addi t0,x31,1600
1:
  amoadd.d.aq t1,zero,(t0)
  beqz t1,1b
  addi t0,x31,512
  .irp i,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    vle64.v v\i,(t0)
    addi t0,t0,32
    fld f\i,(256+8*\i)(x31)
  .endr
  ld t0,1544(x31)
  csrw vcsr,t0
  ld t0,1552(x31)
  csrw fcsr,t0
  ld t0,1560(x31)
  ld t1,1568(x31)
  vsetvl t2,t0,t1
  ld t0,1536(x31)
  csrw vstart,t0
  # A second image in the high half is independently checked on the bus.
  addi t0,x31,1024
  addi t0,t0,1024
  csrw mscratch,t0
  .irp i,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    ld x\i,(8*\i)(x31)
  .endr
  snapshot
  fence rw,rw
  csrr a0,mhartid
  xori a0,a0,4
  addi a0,a0,256
  csrw sscratch,a0
  wfi
