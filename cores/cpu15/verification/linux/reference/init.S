.section .text
.global _start
_start:
    addi sp, sp, -400
    mv a0, sp
    li a7, 160
    ecall
    bnez a0, failed
    lw t0, 0(sp)
    li t1, 0x756e694c
    bne t0, t1, failed
    lbu t0, 4(sp)
    li t1, 0x78
    bne t0, t1, failed
    li t0, 2048
1:  addi t0, t0, -1
    bnez t0, 1b
    la a1, passed_text
    la a2, failed_text
    sub a2, a2, a1
    j print
failed:
    la a1, failed_text
    la a2, _text_end
    sub a2, a2, a1
print:
    li a0, 1
    li a7, 64
    ecall
2:  j 2b
passed_text: .ascii "CPU05_MATCHED_LINUX_USER_OK\n"
.equ passed_len, . - passed_text
failed_text: .ascii "CPU05_MATCHED_LINUX_USER_FAIL\n"
.equ failed_len, . - failed_text

_text_end:
