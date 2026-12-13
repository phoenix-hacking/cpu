#!/usr/bin/env python3
"""Reject incomplete, duplicated, stale and unrelated CPU3 evidence."""
import importlib.util,json,tempfile
from pathlib import Path
H=Path(__file__).resolve().parent
s=importlib.util.spec_from_file_location('runner',H/'run.py');m=importlib.util.module_from_spec(s);s.loader.exec_module(m)
p=(H/'logs/cache-0.log').read_text();n=(H/'logs/mutation-ignore_tag.log').read_text();c=(H/'logs/width-0.log').read_text();line=next(x for x in p.splitlines() if x.startswith('CPU03_CACHE_CELL'));cline=next(x for x in c.splitlines() if x.startswith('CPU03_CORE_CELL'))
cases=[(m.parse_cache,(p.replace(line+'\n','',1),0,0)),(m.parse_cache,(p+line+'\n',0,0)),(m.parse_cache,(p.replace('hits=1','hits=0',1),0,0)),(m.parse_cache,(p,1,0)),(m.parse_cache,(p,0,1)),(m.parse_cache,(p.replace('cycles=120','cycles=119'),0,0)),(m.parse_core,(c.replace(cline+'\n','',1),0,'width',0)),(m.parse_core,(c+cline+'\n',0,'width',0)),(m.parse_core,(c,0,'width',3)),(m.parse_negative,(n,0,'CACHE_VALUE')),(m.parse_negative,(n.replace('CACHE_VALUE','UNRELATED'),1,'CACHE_VALUE')),(m.parse_negative,(n+'CPU99_PASS\n',1,'CACHE_VALUE')),(m.parse_negative,(n+'%Error: other.sv:1: Verilog $stop\n',1,'CACHE_VALUE')),(m.parse_negative,(n+'[9] %Fatal: other.sv:1: Assertion failed in other: UNRELATED\n',1,'CACHE_VALUE'))]
for fn,args in cases:
    try:fn(*args)
    except ValueError:pass
    else:raise SystemExit('FAIL archive accepted invalid raw evidence')
original=m.RESULT;r=json.loads(original.read_text())
with tempfile.TemporaryDirectory() as tmp:
    m.RESULT=Path(tmp)/'bad.json'
    for kind in ('missing-source','wrong-source','missing-run','wrong-binary','unhit-cell','missing-build','missing-mutant-build','run-binary-hash','build-top','build-source','compile-log','mutant-command','missing-build-binary','invalid-build-binary','build-fingerprint'):
        bad=json.loads(json.dumps(r))
        if kind=='missing-source':bad['source_hashes'].pop(next(iter(bad['source_hashes'])))
        elif kind=='wrong-source':bad['source_hashes'][next(iter(bad['source_hashes']))]='0'*64
        elif kind=='missing-run':bad['runs'].pop()
        elif kind=='wrong-binary':bad['runs'][0]['binary']='unrelated'
        elif kind=='unhit-cell':bad['cells'][next(iter(bad['cells']))]=0
        elif kind=='missing-build':bad['builds']=[]
        elif kind=='missing-mutant-build':bad['builds'].pop()
        elif kind=='run-binary-hash':bad['runs'][0]['binary_sha256']='0'*64
        elif kind=='build-top':bad['builds'][0]['command'][bad['builds'][0]['command'].index('--top-module')+1]='wrong_top'
        elif kind=='build-source':bad['builds'][0]['compile_input_hashes'].pop(next(iter(bad['builds'][0]['compile_input_hashes'])))
        elif kind=='compile-log':bad['builds'][0]['log_sha256']='0'*64
        elif kind=='mutant-command':bad['builds'][-1]['command'][-6]='wrong.sv'
        elif kind=='missing-build-binary':bad['builds'][0].pop('binary_sha256')
        elif kind=='invalid-build-binary':bad['builds'][0]['binary_sha256']='bad'
        else:bad['builds'][0]['build_fingerprint']='0'*64
        m.RESULT.write_text(json.dumps(bad))
        try:m.check()
        except (ValueError,KeyError):pass
        else:raise SystemExit('FAIL archive accepted invalid manifest')
m.RESULT=original;m.check();print(f'PASS CPU3 backlog2 archive: {len(cases)+15} adversarial variants rejected')
