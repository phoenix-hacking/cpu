.section .text
.global _start
.option norvc
_start:
    bnez a0, secondary
    li sp, 0x80025e90
    li s3, 0x80027860
    li s2, 0x80027878
    li s5, 0x80025d98
    li t0, 0
    li t1, 24
pattern:
    add t2, s3, t0
    sb t0, 0(t2)
    xori t3, t0, 0x63
    add t2, s2, t0
    sb t3, 0(t2)
    addi t0, t0, 1
    bne t0, t1, pattern
    li s7, 40
again:
    mv a0, s5
    mv a1, s3
    li a2, 24
    j callsite
returned:
    addi s7, s7, -1
    bnez s7, again
    li t0, 0
    li t1, 24
check_byte:
    add t2, s3, t0
    lbu t3, 0(t2)
    bne t3, t0, fail
    xori t3, t0, 0x63
    add t2, s2, t0
    lbu t4, 0(t2)
    bne t3, t4, fail
    addi t0, t0, 1
    bne t0, t1, check_byte
    lla a0, ok_text
    j print
fail:
    lla a0, fail_text
print:
    li t2, 0x10000000
next:
    lbu t0, 0(a0)
    beqz t0, secondary
wait_tx:
    lbu t1, 5(t2)
    andi t1, t1, 32
    beqz t1, wait_tx
    sb t0, 0(t2)
    addi a0, a0, 1
    j next
secondary:
    wfi
    j secondary
ok_text: .asciz "CPU15_RAM_COPY_PROBE_OK\n"
fail_text: .asciz "CPU15_RAM_COPY_PROBE_FAIL\n"

.org 0x542e
.section .text
.option rvc
copy:
    c.addi sp,-16
    c.sdsp s0,0(sp)
    c.sdsp ra,8(sp)
    c.addi4spn s0,sp,16
    c.beqz a2, copy_done
    c.add a2,a0
    c.mv a5,a0
byte_copy:
    lbu a4,0(a1)
    c.addi a5,1
    c.addi a1,1
    sb a4,-1(a5)
    bne a2,a5,byte_copy
copy_done:
    c.ldsp ra,8(sp)
    c.ldsp s0,0(sp)
    c.addi sp,16
    c.jr ra

.org 0xb206
callsite:
    jal ra,copy
    c.mv a1,s2
    c.li a2,24
    c.mv a0,s3
    jal ra,copy
    c.mv a0,s2
    c.mv a1,s5
    c.li a2,24
    c.nop
    jal ra,copy
    j returned
