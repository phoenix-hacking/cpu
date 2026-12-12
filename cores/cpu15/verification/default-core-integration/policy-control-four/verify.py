"""Reuse the original independent checker thresholds and native bin identities at width four."""
from __future__ import annotations
import argparse,copy,hashlib,importlib.util,json,sys
from pathlib import Path

def main():
 p=argparse.ArgumentParser()
 p.add_argument('root',type=Path);p.add_argument('artifacts',type=Path)
 p.add_argument('--build',action='append',choices=['control','runahead'])
 a=p.parse_args()
 root=a.root.resolve()
 folder=root/'cores/cpu15/verification/policy-completion'
 spec=importlib.util.spec_from_file_location('policy_archived_run',folder/'run.py')
 m=importlib.util.module_from_spec(spec);sys.modules[spec.name]=m;spec.loader.exec_module(m)
 manifest=json.loads((folder/'sources.json').read_text())
 inventory=json.loads((folder/'coverage-inventory.json').read_text())['builds']
 sha=lambda b:hashlib.sha256(b).hexdigest()
 results=[]
 for kind in a.build or ('control','runahead'):
  config=copy.deepcopy(manifest['builds'][kind])
  config['begin_fields']['width']=4
  config['parameters']['WIDTH']=4
  for seed in (1,42):
   b=a.artifacts/kind/f'seed-{seed}'
   assert b.with_suffix('.exit').read_text().strip()=='0'
   log=b.with_suffix('.log').read_text()
   result=m.outcome(log,{'seed':seed},config)
   raw=b.with_suffix('.dat').read_bytes() if b.with_suffix('.dat').exists() else __import__('gzip').decompress(b.with_suffix('.dat.gz').read_bytes())
   cov=m.prior.coverage(raw,config,str(root))
   assert {k:sorted(x) for k,x in cov['functional'].items()}==inventory[kind]
   assert all(count>0 for count in cov['functional']['ordinary'].values()) and all(count==0 for count in cov['functional']['illegal'].values())
   results.append({'build':kind,'width':4,'seed':seed,'observations':result,
     'native_bins':cov['functional'],'native_raw_sha256':sha(raw)})
 print(json.dumps(results,indent=2))
if __name__=='__main__':main()
