#!/usr/bin/env python3
import hashlib,json,sys
from pathlib import Path
p=Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).resolve().parent
r=json.loads((p/'receipt.json').read_text())
assert r['scope']=='standalone planner; no production integration'
for name,h in r['published_file_sha256'].items():
    assert hashlib.sha256((p/name).read_bytes()).hexdigest()==h,name
assert (p/'positive.exit').read_text().strip()=='0'
g=(p/'positive.log').read_text()
assert 'CHECKED_CPU15_SELECTIVE_PLAN_MAX_DEPTH entries=16' in g
assert 'CHECKED_CPU15_SELECTIVE_PLAN accepted=512 rejected=4608 edges=6727 transitive_edges=3415 retained=1218' in g
assert '%Error:' not in g and '%Fatal:' not in g
for name,wanted in [('truncated','CPU15_SELECTIVE_GRAPH trial=0'),('no_quiescence','CPU15_SELECTIVE_FAIL_CLOSED class=0')]:
    s=(p/f'{name}.log').read_text()
    assert (p/f'{name}.exit').read_text().strip() in {'1','134'}
    assert '%Fatal:' in s and wanted in s and 'CHECKED_CPU15_SELECTIVE_PLAN' not in s
print('Verified isolated CPU15 planner evidence and two exact negative builds')
