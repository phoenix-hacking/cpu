# All harts update the same counter, then their own 16-byte slot.
.option norvc
csrr a0,mhartid
auipc t0,0
addi t0,t0,1020
li t1,1
amoadd.d.aqrl a1,t1,(t0)
slli t2,a0,4
add t2,t2,t0
sd a0,16(t2)
fence rw,rw
ld a2,16(t2)
wfi
