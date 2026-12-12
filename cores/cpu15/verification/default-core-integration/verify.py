from pathlib import Path
import runpy,sys
here=Path(__file__).resolve().parent
root=Path(sys.argv[1])
r={}
for mode in ('reissue','fallback'):
    for width in ('six','four'):
        name=mode if width=='six' else f'{mode}-four'
        r[name]=runpy.run_path(str(here/f'verify-{mode}-{width}.py'))['check'](root/name)
assert sum(sum(x[1] for x in r[name]) for name in ('reissue','reissue-four'))==544
assert sum(sum(x['records'] for x in r[name]) for name in ('fallback','fallback-four'))==160
print('VERIFIED_CPU15_DEFAULT_SOURCE_FIXTURES width=4,6 retirement_records=704')
