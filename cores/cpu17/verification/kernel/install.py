"""Link an early supervisor-only probe into a disposable Linux 6.12.60 tree."""
from pathlib import Path
import shutil
import sys

src = Path(sys.argv[1])
for name, anchor, fn in [
        ("init/main.c", "\tset_task_stack_end_magic(&init_task);", "cpu17_primary"),
        ("arch/riscv/kernel/smpboot.c", "asmlinkage __visible void smp_callin(void)\n{", "cpu17_secondary")]:
    path = src / name
    text = path.read_text()
    if text.count(anchor) != 1:
        raise ValueError(f"unexpected {name} entry")
    if fn + "();" not in text:
        path.write_text(text.replace(anchor, anchor + "\n\t{ extern void " + fn + "(void); " + fn + "(); }"))
mk = src / "init/Makefile"
if "cpu17_probe.o" not in mk.read_text():
    with mk.open("a") as target:
        target.write("\nobj-y += cpu17_probe.o\n")
shutil.copyfile(Path(__file__).with_name("cpu17_probe.c"), src / "init/cpu17_probe.c")
