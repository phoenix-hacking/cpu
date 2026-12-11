.section .text
.global _start
.option norvc
_start:
    csrr t0,mhartid
    bnez t0, hart1
    lla t0,m_handler
    csrw mtvec,t0
    li t0,0x0c000028
    li t1,3
    sw t1,0(t0)
    li t0,0x0c002000
    li t1,1024
    sw t1,0(t0)
    li t0,0x10000001
    li t1,2
    sb t1,0(t0)             # Acknowledge via IER when the handler runs.
    li t0,0x800
    csrs mie,t0
    csrsi mstatus,8
1:  j 1b
m_handler:
    csrr t0,mcause
    li t1,0x800000000000000b
    bne t0,t1,failed
    li t0,0x0c200004
    lw t1,0(t0)
    li t2,10
    bne t1,t2,failed
    li t2,0x10000001
    sb zero,0(t2)
    sw t1,0(t0)
    li t0,0x0c002000
    sw zero,0(t0)
    lla t0,owner_done
    fence rw,w
    li t1,1
    sw t1,0(t0)
2:  j 2b
hart1:
    # Bare-metal fixture only: PLIC (4 MiB), UART (4 KiB) and this RAM (8 KiB).
    li t0,0x0307ffff
    csrw pmpaddr0,t0
    li t0,0x040001ff
    csrw pmpaddr1,t0
    li t0,0x200003ff
    csrw pmpaddr2,t0
    li t0,0x001f1b1b
    csrw pmpcfg0,t0
    lla t0,m_failed
    csrw mtvec,t0
    lla t0,s_handler
    csrw stvec,t0
    li t0,0x200
    csrs mideleg,t0
    li t0,0x1800
    csrc mstatus,t0
    li t0,0x800
    csrs mstatus,t0
    lla t0,s_entry
    csrw mepc,t0
    mret
s_entry:
    lla t0,owner_done
3:  lw t1,0(t0)
    beqz t1,3b
    fence r,rw
    li t0,0x0c002180
    li t1,1024
    sw t1,0(t0)
    li t0,0x10000001
    li t1,2
    sb t1,0(t0)
    li t0,0x200
    csrs sie,t0
    csrsi sstatus,2
4:  j 4b
s_handler:
    csrr t0,scause
    li t1,0x8000000000000009
    bne t0,t1,failed
    li t0,0x0c203004
    lw t1,0(t0)
    li t2,10
    bne t1,t2,failed
    li t2,0x10000001
    sb zero,0(t2)
    sw t1,0(t0)
    lla a0,ok
    j putstr
m_failed:
failed:
    lla a0,bad
putstr:
    li t2,0x10000000
5:  lbu t0,0(a0)
    beqz t0,7f
6:  lbu t1,5(t2)
    andi t1,t1,32
    beqz t1,6b
    sb t0,0(t2)
    addi a0,a0,1
    j 5b
7:  j 7b
ok: .asciz "CPU15_EXTERNAL_IRQ_OK\n"
bad: .asciz "CPU15_EXTERNAL_IRQ_FAIL\n"
.align 3
owner_done: .word 0
