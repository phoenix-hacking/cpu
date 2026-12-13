"""Link an early supervisor-only probe into a disposable Linux 6.12.60 tree."""
from pathlib import Path
import shutil
import sys

src = Path(sys.argv[1])
for name, anchor, fn in [
        ("init/main.c", "\tset_task_stack_end_magic(&init_task);", "cpu19_primary"),
        ("arch/riscv/kernel/smpboot.c", "asmlinkage __visible void smp_callin(void)\n{", "cpu19_secondary")]:
    path = src / name
    text = path.read_text()
    if text.count(anchor) != 1:
        raise ValueError(f"unexpected {name} entry")
    if fn + "();" not in text:
        path.write_text(text.replace(anchor, anchor + "\n\t{ extern void " + fn + "(void); " + fn + "(); }"))
mk = src / "init/Makefile"
if "cpu19_probe.o" not in mk.read_text():
    with mk.open("a") as target:
        target.write("\nobj-y += cpu19_probe.o\n")
shutil.copyfile(Path(__file__).with_name("cpu19_probe.c"), src / "init/cpu19_probe.c")

# The simulation loader zero-fills the memsz of the Linux load segments.
# Skip the redundant flat-Image clearing loop only in this test profile.
head = src / "arch/riscv/kernel/head.S"
text = head.read_text()
anchor = "\t/* Clear BSS for flat non-ELF images */"
if text.count(anchor) != 1:
    raise ValueError("unexpected Linux BSS initializer")
head.write_text(text.replace(anchor, "\t/* CPU19 loader zeroes BSS before reset release. */\n\tj .Lclear_bss_done"))
