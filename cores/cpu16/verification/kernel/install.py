"""Install the supervisor-only test in a clean, disposable 6.12.60 source tree."""
from pathlib import Path
import shutil
import sys

tree = Path(sys.argv[1])
main = tree/'init/main.c'
anchor = '\tset_task_stack_end_magic(&init_task);'
text = main.read_text()
if text.count(anchor) != 1:
    raise ValueError('Unexpected start_kernel entry')
if 'cpu16_probe();' not in text:
    main.write_text(text.replace(anchor, anchor+'\n\t{ extern void cpu16_probe(void); cpu16_probe(); }'))
makefile = tree/'init/Makefile'
if 'cpu16_probe.o' not in makefile.read_text():
    with makefile.open('a') as target:
        target.write('\nobj-y += cpu16_probe.o\n')
shutil.copyfile(Path(__file__).with_name('cpu16_probe.c'), tree/'init/cpu16_probe.c')
