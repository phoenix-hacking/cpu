.section .text.start,"ax",@progbits
.global _start
_start:
  csrr a0,mhartid
  bnez a0,park
  auipc sp,8
  addi sp,sp,-24
  call poll
park:
  wfi
  j park
