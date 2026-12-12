"""Build a deliberate isolated same-bank refill-priority fault."""
from pathlib import Path
from hashlib import sha256
import sys,json
root,base,out=[Path(x).resolve() for x in sys.argv[1:]]
r=json.loads((base/'portable/receipt.json').read_bytes())
p='cores/cpu15/rtl/runahead_integrated/cpu15_runahead_dcache.sv'
x=(root/p).read_text()
old='if(prefetch_fill_version_i==version_d&&!refill_bank_o[fill_bank]&&'
new='if(prefetch_fill_version_i==version_d&&'
assert x.count(old)==1
mut=out/Path(p).name;mut.write_text(x.replace(old,new,1))
files=(base/'sources.f').read_text().splitlines()
assert files.count(p)==1
(out/'sources.f').write_text('\n'.join(str(mut) if q==p else q for q in files)+'\n')
print(sha256((root/p).read_bytes()).hexdigest(),sha256(mut.read_bytes()).hexdigest())
