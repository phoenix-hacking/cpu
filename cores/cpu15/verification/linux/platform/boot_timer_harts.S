.section .text
.global _start
.align 2
.option norvc
_start:
    csrr s0, mhartid
    slli s1, s0, 3
    li t0, 0x02004000
    add s2, t0, s1
    lla t0, irq_handler
    csrw mtvec, t0
    li t0, 0x0200bff8
    ld t1, 0(t0)
    addi t1, t1, 1024
    sd t1, 0(s2)
    li t0, 128
    csrs mie, t0
    csrsi mstatus, 8
1:  j 1b
.align 2
irq_handler:
    csrr t0, mcause
    li t1, 0x8000000000000007
    bne t0, t1, bad
    li t0, -1
    sd t0, 0(s2)
    li t2, 0x71a000
    or t2, t2, s0
    j emit
bad:
    li t2, 0xbad
emit:
    li t0, 0x10000100
    add t0, t0, s1
    sd t2, 0(t0)
2:  j 2b
