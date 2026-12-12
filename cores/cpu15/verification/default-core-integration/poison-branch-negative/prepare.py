"""Mutate one actual poisoned-branch decision without changing the oracle."""
import sys
from pathlib import Path
root,base,out=[Path(x).resolve() for x in sys.argv[1:]]
p='cores/cpu15/rtl/runahead_integrated/cpu15_runahead_engine.sv'
old='pseudo_o.branch_taken=!map_poison&&(decoded==D_BEQ?map_taken:!map_taken);'
new='pseudo_o.branch_taken=map_poison||(decoded==D_BEQ?map_taken:!map_taken);'
x=(root/p).read_text();assert x.count(old)==1
variant=out/Path(p).name;variant.write_text(x.replace(old,new,1))
ls=(base/'sources.f').read_text().splitlines();assert ls.count(p)==1
(out/'sources.f').write_text('\n'.join(str(variant) if q==p else q for q in ls)+'\n')
