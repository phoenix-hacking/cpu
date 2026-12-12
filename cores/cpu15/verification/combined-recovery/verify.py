from pathlib import Path
import re,runpy,sys
here=Path(__file__).parent
root=Path(sys.argv[1])
reissue=runpy.run_path(str(here/'verify-reissue.py'))['check'](root/'reissue')
lock=runpy.run_path(str(here/'verify-lock.py'))['check'](root/'lock')
for seed in (1,42):
    s=(root/'lock'/f'seed-{seed}.log').read_text()
    assert re.findall(r'^CPU15_COMBINED_WARM_FALLBACK epoch=(\d+) token=(\d+)$',s,re.M)==[('0','27'),('1','27')]
assert sum(r[1] for r in reissue)==272 and sum(r['retirements'] for r in lock)==212
print('VERIFIED_CPU15_COMBINED_RECOVERY retirement_checks=484 seeds=1,42')
