"""Bound per-compiler memory for template-heavy native UVM translation units."""
from pathlib import Path
import sys
p = Path(sys.argv[1])
mk = p/'Vcpu23_uvm_top_classes.mk'
text = mk.read_text()
for line in text.splitlines():
    if not line.startswith('VM_') or 'io_batch_' not in line:
        continue
    cap=140 if 'SLOW' in line else 80
    for name in line.split()[2:]:
        if not name.startswith('io_batch_'):
            continue
        files=(p/(name+'.cpp')).read_text().splitlines(keepends=True)
        if len(files)<=cap:
            continue
        half=(len(files)+1)//2 if len(files)<=2*cap else cap
        parts=[]
        for i in range(0,len(files),half):
            sub=f'{name}_part{i}'
            (p/(sub+'.cpp')).write_text(''.join(files[i:i+half]))
            parts.append(sub)
        text=text.replace(name,' '.join(parts))
mk.write_text(text)
