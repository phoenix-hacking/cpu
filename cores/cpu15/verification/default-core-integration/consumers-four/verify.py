"""Run the established native policy dependent-consumer oracle at the exact observed width."""
from pathlib import Path
import gzip,importlib.util,json,sys
root,run=[Path(x).resolve() for x in sys.argv[1:3]]
width=int(sys.argv[3]) if len(sys.argv)>3 else 4
base=root/'cores/cpu15/verification/policy-uvm'
spec=importlib.util.spec_from_file_location('cpu15_exact_policy_probes_archive',base/'run.py')
oracle=importlib.util.module_from_spec(spec);sys.modules[spec.name]=oracle;spec.loader.exec_module(oracle)
manifest=json.loads((base/'sources.json').read_text())
config=dict(manifest['builds']['consumers-6'],width=width)
r=[]
for seed in (1,42):
 f=run/f'seed-{seed}';rc=int(f.with_suffix('.exit').read_text());assert rc==0
 row=next(x for x in manifest['runs'] if x['group']=='consumers' and x['seed']==seed)
 row={**row,'build':f'consumers-{width}','name':f'consumers-{width}-seed-{seed}'}
 obs=oracle.outcome(f.with_suffix('.log').read_text(),row,config)
 raw=f.with_suffix('.dat'); data=raw.read_bytes() if raw.exists() else gzip.decompress(f.with_suffix('.dat.gz').read_bytes())
 coverage=oracle.coverage(data,config,row,str(root))
 r.append({'seed':seed,'width':width,'exit':rc,'outcome':obs,'coverage':coverage})
print(json.dumps(r,indent=2))
