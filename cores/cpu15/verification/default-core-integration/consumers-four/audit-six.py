"""Revalidate exact six-wide native consumer evidence from the authenticated action ZIP."""
from hashlib import sha256
from io import BytesIO
from pathlib import Path
from zipfile import ZipFile
import gzip,importlib.util,json,sys
root,outer=map(Path,sys.argv[1:])
b='cores/cpu15/verification/policy-uvm'
sp=importlib.util.spec_from_file_location('cpu15_exact_policy_consumer_suite',root/b/'run.py')
check=importlib.util.module_from_spec(sp);sys.modules[sp.name]=check;sp.loader.exec_module(check)
m=json.loads((root/b/'sources.json').read_bytes())
h=lambda x:sha256(x).hexdigest()
prefix='build/cpu15-policy-uvm/'
with ZipFile(outer) as durable:
 original=durable.read('actions/policy-uvm-16594113898.zip')
with ZipFile(BytesIO(original)) as artifact:
 certificate_raw=artifact.read('evidence.json'); proof_raw=artifact.read('evidence-run.zip')
cert=json.loads(certificate_raw)
digest={}
for path,expected in cert['source_hashes'].items():
 p=(root/path).resolve();assert p.is_relative_to(root.resolve())
 digest[path]=h(p.read_bytes());assert digest[path]==expected,path
results=[]
with ZipFile(BytesIO(proof_raw)) as suite:
 def read(path):
  data=suite.read(path);expected=cert['artifacts'][path]
  assert h(data)==expected['sha256'] and len(data)==expected['bytes'],path
  return data
 built=read(prefix+'builds/consumers-6.json');bld=json.loads(built)
 exe=read(bld['binary']);assert h(exe)==bld['binary_sha256']
 for seed in (1,42):
  rr=read(prefix+f'receipts/consumers-6-seed-{seed}.json');r=json.loads(rr)
  case=next(x for x in m['runs'] if x['group']=='consumers' and x['seed']==seed)
  assert r['source_hashes']==digest and r['run']==case
  assert r['build_receipt_sha256']==h(built) and r['binary_sha256']==h(exe)
  ex=r['execution']; log=read(ex['log'])
  assert h(log)==ex['log_sha256'] and ex['exit_code']==0 and not ex['timed_out']
  rec=check.outcome(log.decode(),case,m['builds']['consumers-6']);assert rec==r['observed']
  cov_bytes=read(r['coverage']['path']);assert h(cov_bytes)==r['coverage']['sha256']
  cov=check.coverage(gzip.decompress(cov_bytes),m['builds']['consumers-6'],case,r['workspace'])
  assert cov=={k:v for k,v in r['coverage'].items() if k not in ('sha256','path')}
  results.append({'seed':seed,'width':6,'outcome':rec,'native_coverage':cov['qualification'],
                  'raw_log_sha256':h(log),'coverage_gzip_sha256':h(cov_bytes),'run_receipt_sha256':h(rr)})
print(json.dumps({'scope':'Exact authenticated six-wide original native consumers; independent artifact revalidation, no reruns.',
 'candidate':'6468285166334f80b05d4eead917baf05ac46f52','workflow':48915284234,'artifact_id':16594113898,
 'artifact_zip_sha256':h(original),'certificate_sha256':h(certificate_raw),'evidence_zip_sha256':h(proof_raw),
 'build_receipt_sha256':h(built),'elf_sha256':h(exe),'source_hashes':digest,'runs':results},indent=2))
