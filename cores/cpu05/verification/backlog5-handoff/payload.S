/* Actual CPU5 boot-boundary workload. Inputs are a memory-resident firmware
 * handoff configuration; the testbench never writes DUT registers or CSRs.
 * x20..x24 preserve the observed incoming ABI and DTB header through Sv39/U.
 */
.option norvc
.option norelax
.section .text.entry,"ax"
.global _start
_start:
  li t0, 0x8000f000
  ld a0, 0(t0)
  ld a1, 8(t0)
  ld t1, 16(t0)
  ld a2, 24(t0)
  ld a3, 32(t0)
  csrw satp, t1
  li t1, -1
  csrw pmpaddr0, t1
  li t1, 0x1f
  csrw pmpcfg0, t1
  li t1, 0x80001000
  csrw mepc, t1
  li t1, 0x40800 /* SUM=1, MPP=S; interrupts remain masked. */
  csrw mstatus, t1
  mret

/* Region0 RAM and region2 mtimecmp use LD; the UART is byte-wide and
 * the PLIC requires a 32-bit access. Each milestone retires one read. */
.macro region_read
  li t0, 1
  beq a3, t0, .Lbyte\@
  li t0, 3
  beq a3, t0, .Lword\@
  ld x23, 0(a2)
  j .Ldone\@
.Lbyte\@:
  lbu x23, 0(a2)
  j .Ldone\@
.Lword\@:
  lwu x23, 0(a2)
.Ldone\@:
.endm

.section .text.supervisor,"ax"
  mv x20, a0
  mv x21, a1
  csrr x22, satp
  lwu x24, 0(a1)
  region_read
  li x31, 0x501 /* supervisor entry, incoming ABI snapshot */
  li t0, 0x8000000000080004
  csrw satp, t0
  sfence.vma
  andi a2, a2, 0x7ff
  li t0, 0x40001000
  add a2, a2, t0
  region_read
  li x31, 0x502 /* supervisor after the configured Sv39 transition */
  li t0, 0x40000000
  csrw sepc, t0
  li t0, 0x40000 /* SUM=1, SPP=U. */
  csrw sstatus, t0
  sret

.section .text.user,"ax"
  region_read
  li x31, 0x503 /* translated user payload, same saved incoming ABI */
1: j 1b
