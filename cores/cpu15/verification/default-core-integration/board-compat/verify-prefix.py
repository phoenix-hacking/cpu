import re
import sys
from pathlib import Path
OBS=('CPU15_HSM_PROGRESS ','CPU15_BOOT_TRANSPORT ','CHECKED CPU15_SBI_HSM ')
def read(path:Path):
    return [line.strip() for line in path.read_text().splitlines() if line.startswith(OBS)]
baseline=read(Path(sys.argv[1]))
sample=read(Path(sys.argv[2]))
assert baseline and sample,'Missing observation prefix'
assert len(sample)<=len(baseline),'Candidate added unexpected guard checkpoints'
for i,(a,b) in enumerate(zip(baseline,sample)):
    if a!=b:
        raise SystemExit(f'Archived comparison diverged at observation {i+1}')
live=len(sys.argv)>3 and sys.argv[3]=='live'
if not live:
    assert len(sample)==len(baseline),'Missing complete observations'
    assert sum(line.startswith(OBS[2]) for line in sample)==1,'Missing unique completed HSM marker'
    assert re.fullmatch(r'CHECKED CPU15_SBI_HSM cycles=\d+ s_events=[1-9]\d*/[1-9]\d* traps=\d+/\d+',sample[-1])
print(f'CPU15_HSM_COMPAT_MATCH observations={len(sample)} complete={int(not live)}')
