# CPU5 executable M/S/U Sv39 demonstration. All addresses are physical until
# S mode enables satp; the user code at physical0x80008000 runs at VA0x40000000.
# The machine and supervisor handlers reserve x28-x31 for this finite test.
.org 0x0000
machine_entry:
    li x5, 0x80000400
    csrw mtvec, x5
    li x5, 0x200039ff
    csrw pmpaddr0, x5
    li x5, -1
    csrw pmpaddr1, x5
    li x5, 0x1f18
    csrw pmpcfg0, x5
    li x5, 0xa1a0
    csrw medeleg, x5
    li x5, 7
    csrw mcounteren, x5
    li x5, 0x80
    csrw mie, x5
    li x5, 0x80000800
    csrw mepc, x5
    li x5, 0x880
    csrw mstatus, x5
    csrr x10, mhartid
    li x11, 0x80010000
    mret
.org 0x0400
machine_trap:
    csrr x28, mcause
    blt x28, x0, machine_timer
machine_failure:
    li x31, 0x8000c038
    li x30, -1
    sd x30, 0(x31)
    wfi
    jal x0, machine_failure
machine_timer:
    andi x28, x28, 2047
    li x30, 7
    bne x28, x30, machine_failure
    li x29, 0x02004000
    li x30, -1
    sd x30, 0(x29)
    addi x18, x18, 1
    mret
.org 0x0800
supervisor_entry:
    li x20, 0x8000c000
    sd x10, 0(x20)
    sd x11, 8(x20)
    csrr x5, satp
    sd x5, 16(x20)
    li x5, 0x8000000000080004
    csrw satp, x5
    sfence.vma
    li x5, 0x80001400
    csrw stvec, x5
    li x18, 0
    li x19, 0
    li x5, 0x40000000
    csrw sepc, x5
    csrw sstatus, x0
    sret
.org 0x1000
supervisor_complete:
    li x20, 0x8000c000
    sd x19, 32(x20)
    li x5, 0x0200bff8
    ld x6, 0(x5)
    addi x6, x6, 1024
    li x5, 0x02004000
    sd x6, 0(x5)
    wfi
    sd x18, 40(x20)
    jal x0, platform_devices
console_complete:
    li x6, 0x43505535
    sd x6, 48(x20)
    li x5, 0x10000000
    li x6, 83
    sb x6, 0(x5)
    li x6, 86
    sb x6, 0(x5)
    li x6, 51
    sb x6, 0(x5)
    li x6, 57
    sb x6, 0(x5)
    li x6, 32
    sb x6, 0(x5)
    li x6, 79
    sb x6, 0(x5)
    li x6, 75
    sb x6, 0(x5)
    li x6, 10
    sb x6, 0(x5)
completed_wait:
    wfi
    jal x0, completed_wait
.org 0x1400
supervisor_trap:
    csrr x28, scause
    addi x19, x19, 1
    li x30, 8
    beq x28, x30, user_completed
    csrr x29, sepc
    addi x29, x29, 4
    csrw sepc, x29
    sret
user_completed:
    li x29, 0x80001000
    csrw sepc, x29
    li x30, 256
    csrrs x0, sstatus, x30
    sret
# Exercise devices with SEIE/MEIE masked: pending and claim/complete are visible
# without adding an architectural interrupt to the one-timer-IRQ workload.
.org 0x1800
platform_devices:
    li x21, 0x10000000
    li x22, 0x0c000000
    li x23, 0x0c001000
    li x24, 0x0c201000
    li x25, 0x0c200000
    li x26, 0x0c002000
    li x6, 2
    sw x6, 4(x22)
    li x6, 3
    sw x6, 40(x22)
    li x6, 0x402
    sw x6, 128(x26)
    li x6, 3
    sw x6, 0(x24)
    li x6, 1
    sb x6, 1(x21)
# The bench drives external source1 high and supplies RX bytes A6,5C here.
# The second byte must stay held at the pin while the first occupies RX.
    sd x6, 64(x20)
    lw x7, 0(x23)
    sd x7, 72(x20)
    sw x0, 0(x24)
    lw x7, 4(x24)
    sd x7, 80(x20)
# Source10 wins over source1. Mask the lower priority before the empty claim.
    li x6, 2
    sw x6, 0(x24)
    lw x7, 4(x24)
    sd x7, 88(x20)
    lw x7, 0(x23)
    sd x7, 96(x20)
    lbu x7, 0(x21)
    sd x7, 104(x20)
    lbu x7, 2(x21)
    sd x7, 112(x20)
    lbu x7, 5(x21)
    sd x7, 120(x20)
# Completing source10 while the second RX byte is held must re-pend it.
    li x6, 10
    sw x6, 4(x24)
    lw x7, 0(x23)
    sd x7, 128(x20)
    lw x7, 4(x24)
    sd x7, 136(x20)
    lbu x7, 0(x21)
    sd x7, 144(x20)
    sw x6, 4(x24)
    lbu x7, 2(x21)
    sd x7, 152(x20)
    lbu x7, 5(x21)
    sd x7, 160(x20)
    lw x7, 0(x23)
    sd x7, 168(x20)
# Route the still-pending external source to M context, then claim it once.
    li x6, 2
    sw x6, 0(x26)
    lw x7, 4(x25)
    sd x7, 176(x20)
    lw x7, 4(x25)
    sd x7, 184(x20)
# Marker2 tells the bench to lower the pin before completion.
    sd x6, 64(x20)
    li x6, 1
    sw x6, 4(x25)
    lw x7, 0(x23)
    sd x7, 192(x20)
    lw x7, 4(x25)
    sd x7, 200(x20)
    lw x7, 4(x24)
    sd x7, 208(x20)
    lw x7, 0(x26)
    sd x7, 216(x20)
    lw x7, 128(x26)
    sd x7, 224(x20)
    lw x7, 0(x24)
    sd x7, 232(x20)
    lw x7, 40(x22)
    sd x7, 240(x20)
    sb x0, 1(x21)
    sw x0, 128(x26)
    sw x0, 0(x26)
    li x6, 0x504c4943
    sd x6, 248(x20)
    jal x0, console_complete
# Sv39 root: identity-mapped devices and supervisor RAM, plus user subtree.
.org 0x4000
    .quad 0x00000000000000cf
    .quad 0x0000000020001401
    .quad 0x00000000200000cf
.org 0x5000
    .quad 0x0000000020001801
.org 0x6000
    .quad 0x00000000200020db
    .quad 0x00000000200030d7
    .quad 0x00000000200034d3
    .quad 0x00000000200038d7
.org 0x8000
user_entry:
    li x20, 0x40001000
    li x5, 0x12345678
    sd x5, 24(x20)
    li x6, 0x40002000
    sd x5, 0(x6)
    li x6, 0x40003000
    sd x5, 0(x6)
    li x6, 0x40004000
    ld x7, 0(x6)
    ecall
    jal x0, user_entry
.org 0xd000
    .quad 0x1122334455667788
.org 0xe000
    .quad 0x8877665544332211
