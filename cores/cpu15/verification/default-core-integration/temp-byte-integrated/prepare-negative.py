"""One RTL control: incorrectly preserve a known-byte flag on poison overwrite."""
from pathlib import Path
import sys
root,out=[Path(x).resolve() for x in sys.argv[1:]]
path='cores/cpu15/rtl/runahead/cpu15_runahead_temp_store.sv'
text=(root/path).read_text()
old='poison_d[index][offset]=store_poison_i[b];'
assert text.count(old)==1
dest=out/'mutant'/'cpu15_runahead_temp_store.sv'
dest.parent.mkdir(exist_ok=True)
dest.write_text(text.replace(old,"if (!store_poison_i[b]) poison_d[index][offset]=1'b0;",1))
ordered=(out/'sources.f').read_text().splitlines()
assert ordered.count(path)==1
(out/'negative-sources.f').write_text('\n'.join(str(dest) if f==path else f for f in ordered)+'\n')
