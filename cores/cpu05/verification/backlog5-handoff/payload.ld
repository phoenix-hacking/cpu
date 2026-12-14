OUTPUT_ARCH(riscv)
ENTRY(_start)
SECTIONS {
  . = 0x80000000;
  .entry : { *(.text.entry) }
  . = 0x80001000;
  .supervisor : { *(.text.supervisor) }
  . = 0x80008000;
  .user : { *(.text.user) }
  /DISCARD/ : { *(.comment) *(.riscv.attributes) *(.note*) }
}
