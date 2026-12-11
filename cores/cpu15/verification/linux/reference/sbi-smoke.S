.section .text
.global _start
.align 2
_start:
    bnez a0, fail
    li t0, 0x82200000 # Generic OpenSBI relocates the ROM-supplied FDT.
    bne a1, t0, fail
    lwu t0, 0(a1)
    li t1, 0xedfe0dd0
    bne t0, t1, fail
    csrr t0, satp
    bnez t0, fail
    # SBI BASE: probe TIME extension.
    li a7, 0x10
    li a6, 3
    li a0, 0x54494d45
    ecall
    bnez a0, fail
    li t0, 1
    bne a1, t0, fail
    # Verify actual S-mode delivery, not only an SBI return or UART banner.
    lla t0, timer_trap
    csrw stvec, t0
    rdtime t0
    li t1, 16384
    add a0, t0, t1
    li a7, 0x54494d45
    li a6, 0
    ecall
    bnez a0, fail
    li t0, 0x20
    csrs sie, t0
    csrsi sstatus, 2
1:  j 1b
.align 2
timer_trap:
    csrr t0, scause
    li t1, 0x8000000000000005
    bne t0, t1, fail
    csrw sie, zero
    lla a0, ok_text
    j print
fail:
    lla a0, fail_text
print:
    li t2, 0x10000000
2:  lbu t0, 0(a0)
    beqz t0, 4f
3:  lbu t1, 5(t2)
    andi t1, t1, 32
    beqz t1, 3b
    sb t0, 0(t2)
    addi a0, a0, 1
    j 2b
4:  wfi
    j 4b
ok_text: .asciz "CPU05_SBI_TIMER_TRAP_OK\n"
fail_text: .asciz "CPU05_SBI_SMOKE_FAIL\n"
