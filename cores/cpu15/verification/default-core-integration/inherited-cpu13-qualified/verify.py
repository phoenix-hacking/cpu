"""Revalidate accepted archived CPU13 qualification against current source bytes."""
from hashlib import sha256
import json
from pathlib import Path
import sys
from zipfile import ZipFile
root=Path(sys.argv[1]).resolve()
base='cores/cpu13/verification/evidence/'
q=root/base/'qualification-run'
sha=lambda f:sha256(f.read_bytes()).hexdigest()
load=lambda f:json.loads(f.read_bytes())
def inside(root_path, name):
    p=(root_path/name).resolve()
    assert p.is_relative_to(root_path) and p.is_file(), name
    return p
sums={}
for line in (q/'SHA256SUMS').read_text().splitlines():
    digest,name=line.split('  ',1)
    assert name not in sums and sha(inside(q,name))==digest,name
    sums[name]=digest
m=load(q/'manifest.json')
assert m['cpu']==13 and m['kind']=='completed_qualification_execution_audit'
assert len(sums)==33 and len(m['files'])==32
for f in m['files']:
    p=inside(q,f['path'])
    assert p.stat().st_size==f['bytes'] and sha(p)==f['sha256'],f['path']
state=load(q/'current-campaign-completion.json')
assert state['status']=='pass'
steps=('fusion-guards','validate-fusion-guards','uvm-campaign','coverage','report','validate-final-fusion-guards','write-finish','graduation','curriculum-check')
assert tuple(x['name'] for x in m['accepted_steps'])==steps==tuple(x['name'] for x in state['steps'])
for a,b in zip(m['accepted_steps'],state['steps']):
    assert a['exit_code']==b['exit_code']==0
    assert a['log_sha256']==b['log_sha256']==sha(q/'logs'/Path(a['log']).name)
ns=list((q/'namespace').glob('*-graduation.json'));assert len(ns)==1
n=load(ns[0]);assert n['action']=='graduation' and n['exit_code']==0
assert n['log_sha256']==sha(ns[0].with_suffix('.log'))
assert n['original_proof']==m['original_formal_proof']
old_log=(q/'logs/completion-graduation.log').read_text()
required=('CPU13_GRADUATION_PASS canonical_outcomes=751 positive_runs=694 checker_negatives=57 safety_cases=14 reached_covers=84',
          'CPU13: 12 checked, 0 open, 1 inapplicable; 12 mandatory scenarios',
          'CPU13_REVALIDATION_END graduation exit=0')
assert all(old_log.splitlines().count(line)==1 for line in required)
new=(root/'tools/coverage-audit.py').read_text()
old=(q/'sources/coverage-audit.py').read_text()
start=new.index('    if cpu == 14:',new.index('def check_bin_closure(cpu: int)'))
end=new.index('    directory =',start)
assert new[:start]+new[end:]==old and sha(q/'sources/coverage-audit.py')==m['resumption']['coverage_audit_sha256']
c=load(q/'certificates/graduation.json');g=load(q/'certificates/fusion-smoke-guards.json')
want={'status':'pass','cpu':13,'canonical_outcomes':751,'positive_runs':694,'checker_negatives':57,
      'defined':17,'hit':17,'unhit':[],'safety_cases':14,'reached_covers':84}
assert all(c[k]==v for k,v in want.items())
assert g['status']=='pass'
src={'graduation':c['source_hashes'],'fusion_guards':g['source_hashes'],'formal':n['current_formal_source_hashes']}
assert {k:len(v) for k,v in src.items()}=={'graduation':141,'fusion_guards':88,'formal':19}
for group in src.values():
    for path,d in group.items():
        assert sha(inside(root,path))==d,path
p=root/base/'formal-proof-archive.zip';proof=n['original_proof']
assert proof['artifact_sha256']==sha(p)
with ZipFile(p) as z:
    info='cores/cpu13/verification/formal/evidence.json'
    assert z.namelist().count(info)==1 and sha256(z.read(info)).hexdigest()==proof['certificate_sha256']
print(json.dumps({
 'scope':'Reuse earlier completed CPU13 finite qualification by exact archived source inventory. The separate exact-candidate Actions aggregate cancellation is unchanged. No hardware tests or proofs rerun.',
 'candidate_commit':'6468285166334f80b05d4eead917baf05ac46f52',
 'candidate_tree':'8ee6077dcc041f1be848e2d757cd744ce0953600',
 'archived_package_digests':sums,'accepted_steps':[{k:a[k] for k in ('name','exit_code','log_sha256')} for a in m['accepted_steps']],
 'candidate_input_digests':src,'archived_final':want,'formal_archive_sha256':sha(p),
 'formal_original_run':proof['workflow_run_id'],'final_grad_log_sha256':sha(q/'logs/completion-graduation.log'),
 'coverage_audit_archived_sha256':sha(q/'sources/coverage-audit.py'),
 'coverage_audit_candidate_sha256':sha(root/'tools/coverage-audit.py'),
 'coverage_audit_difference':'Candidate adds only a CPU14-specific early branch; CPU13 evaluation body unchanged.',
},indent=2))
