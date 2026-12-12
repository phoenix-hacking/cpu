"""Read-only checks of inherited CPU13/14 evidence; neither builds nor reruns tests."""
from collections import Counter
from hashlib import sha256
from pathlib import Path
import json,subprocess,sys,zipfile
root,a13,a14,out=map(Path,sys.argv[1:])
sha=lambda b:sha256(b).hexdigest()
candidate='6468285166334f80b05d4eead917baf05ac46f52'
g='cores/cpu13/verification/evidence/graduation.json'
def source(p):return (root/p).read_bytes()
with zipfile.ZipFile(a13) as z:
 assert z.testzip() is None
 names=set(z.namelist())
 def obj(p):return json.loads(z.read(p))
 a=obj(g)
 assert a['status']=='pass' and a['positive_runs']==694 and a['checker_negatives']==57
 generated=[]
 for p,h in a['source_hashes'].items():
  if sha(source(p))!=h:
   assert p in names and sha(z.read(p))==h,p
   generated.append(p)
 assert set(generated)=={'cores/cpu13/verification/evidence/fusion-smoke-guards.json','cores/cpu13/verification/formal/evidence.json'}
 formal=obj('cores/cpu13/verification/formal/evidence.json')
 assert formal['status']=='pass' and all(sha(source(p))==h for p,h in formal['source_hashes'].items())
 tallies=Counter();result_paths=set();runner={}
 for path in sorted(names):
  if path.startswith('build/cpu13/results/') and path.endswith('.log.run.json'):
   r=obj(path)
   assert r['host_supervision']['completed']
   assert r['log']==path[:-9] and sha(z.read(r['log']))==r['log_sha256']
   assert r['log'] not in result_paths
   result_paths.add(r['log']);tallies[(r['result'],r['host_supervision']['exit_code'])]+=1
   for p,h in r['runner_hashes'].items():assert runner.setdefault(p,h)==h
 assert len(result_paths)==751 and all(sha(source(p))==h for p,h in runner.items())
 assert tallies==Counter({('pass',0):694,('expected_failure',1):37,('expected_failure',0):20})
 cov=obj('build/cpu13/coverage-report.json')
 assert cov['status']=='pass' and len(cov['inputs'])==408
 for r in cov['inputs']:assert r['log'] in result_paths and sha(z.read(r['log']))==r['log_sha256']
 assert sha(z.read(cov['merged']))==cov['merged_sha256']
 assert not any(r['coverage'] in names for r in cov['inputs'])
 cpu13={'action_run':48915284140,'aggregate_job':150479278812,'aggregate_workflow_state':'cancelled',
   'artifact':16598579670,'archive_sha256':sha(a13.read_bytes()),'native_log_receipts':len(result_paths),
   'positive_log_receipts':694,'expected_control_log_receipts':57,'coverage_input_logs':408,
   'candidate_source_digests':len(a['source_hashes'])-len(generated),
   'derived_artifact_members':sorted(generated),'formal_source_digests':len(formal['source_hashes']),
   'archive_graduation_certificate_status':a['status'],'merged_coverage_digest_matched':True,
   'individual_native_coverage_databases_in_this_zip':0}
with zipfile.ZipFile(a14) as z:
 assert z.testzip() is None
 a=json.loads(z.read('manifest.json'))
 assert a['checkout_sha']==candidate and a['workflow_run_id']=='48915284170' and len(a['files'])==6735
 cpu14={'action_run':48915284170,'workflow_state':'success','manifest_artifact':16600787404,
  'manifest_archive_sha256':sha(a14.read_bytes()),'handoff_files_declared':len(a['files']),
  'graduation_file_identity':a['files']['cores/cpu14/verification/evidence/qualification/graduation.json'],
  'qualification_payloads_revalidated_by_this_script':False}
out.write_text(json.dumps({'cpu15_candidate':candidate,'scope':'Inherited-run receipt audit only','cpu13':cpu13,'cpu14':cpu14,'cpu15_stage_graduation':'open'},indent=2)+'\n')
