"""Check all 64 bins in the Verilator native coverage export independently."""
from itertools import product
from pathlib import Path
import re

bins = {}
pattern = re.compile(r"usage\.all_shapes\.<contexts\[(\d+)\],rows\[(\d+)\],columns\[(\d+)\],lengths\[(\d+)\]>' (\d+)$")
for line in Path('obj_dir/uvm.dat').read_text().splitlines():
    match = pattern.search(line)
    if match:
        *indices, hits = map(int, match.groups())
        key = tuple(indices)
        if key in bins:
            raise ValueError(f'duplicate native cross {key}')
        bins[key] = hits
expected = {key: 2 for key in product(range(4), range(2), range(2), range(4))}
if bins != expected:
    raise ValueError('Missing or miscounted native cross bins')
for (ctx, m, n, k), count in sorted(bins.items()):
    print(f'UVMBIN ctx={ctx} m={m+1} n={n+1} k={k+1} count={count}')
