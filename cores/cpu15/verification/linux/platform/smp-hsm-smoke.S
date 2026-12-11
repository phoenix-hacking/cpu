.section .text
.global _start
.align 2
.option norvc
_start:
    li t0,1
    bgtu a0,t0,failed
    mv s0,a0
    csrr t0, satp
    bnez t0, failed
    lwu t0, 0(a1)
    li t1, 0xedfe0dd0
    bne t0, t1, failed
    li a7, 0x10
    li a6, 3
    li a0, 0x48534d
    ecall
    bnez a0, failed
    beqz a1, failed
    li a7, 0x48534d
    li a6, 0
    xori a0,s0,1
    lla a1, secondary
    xori a2,a0,0x5a
    ecall
    bnez a0, failed
    lla t0, flag
    li t2, 0x534d5001
1:  lw t1, 0(t0)
    beqz t1, 1b
    fence r, rw
    bne t1, t2, failed
    lla a0, pass_msg
    j uart
.align 2
secondary:
    li t0,1
    bgtu a0,t0,failed
    xori t0,a0,0x5a
    bne a1,t0,failed
    csrr t0, satp
    bnez t0, failed
    lla t0, flag
    li t1, 0x534d5001
    fence rw,w
    sw t1, 0(t0)
2:  j 2b
failed:
    lla a0, fail_msg
uart:
    li t2, 0x10000000
3:  lbu t0, 0(a0)
    beqz t0, 5f
4:  lbu t1, 5(t2)
    andi t1, t1, 32
    beqz t1, 4b
    sb t0, 0(t2)
    addi a0,a0,1
    j 3b
5:  j 5b
pass_msg: .asciz "CPU15_SBI_HSM_OK\n"
fail_msg: .asciz "CPU15_SBI_HSM_FAIL\n"
.align 3
flag: .word 0
