#!/usr/bin/env python3
"""Reject truncated/duplicate/falsified CPU1 raw evidence."""
import importlib.util,json,tempfile
from pathlib import Path
H=Path(__file__).resolve().parent
s=importlib.util.spec_from_file_location('runner',H/'run.py');m=importlib.util.module_from_spec(s);s.loader.exec_module(m)
p=(H/'logs/delay-0.log').read_text();n=(H/'logs/negative-fault.log').read_text();line=next(x for x in p.splitlines() if x.startswith('CPU01_B2_CELL'))
cases=[(p.replace(line+'\n','',1),0,False),(p+line+'\n',0,False),(p.replace('hits=1','hits=0',1),0,False),(p,1,False),(n,0,True),(n.replace('CPU01_B2_RETIRE','UNRELATED'),1,True),(n+'CPU99_PASS\n',1,True),(n+'%Error: unrelated.sv:1: Verilog $stop\n',1,True),(n+'[9] %Fatal: unrelated.sv:1: Assertion failed in other: UNRELATED\n',1,True)]
for text,code,neg in cases:
    try:m.parse(text,code,neg)
    except ValueError:pass
    else:raise SystemExit('FAIL archive accepted invalid evidence')
original=m.RESULT;r=json.loads(original.read_text())
with tempfile.TemporaryDirectory() as tmp:
    m.RESULT=Path(tmp)/'bad.json'
    for kind in ('compile-log','compile-command','missing-command','compile-source','binary','run-binary','missing-binary','build-receipt'):
        bad=json.loads(json.dumps(r))
        if kind=='compile-log':bad['compile_log_sha256']='0'*64
        elif kind=='compile-command':bad['compile_command'][bad['compile_command'].index('--top-module')+1]='other_top'
        elif kind=='missing-command':bad.pop('compile_command')
        elif kind=='compile-source':bad['compile_input_hashes'].pop(next(iter(bad['compile_input_hashes'])))
        elif kind=='binary':bad['binary_sha256']='invalid'
        elif kind=='run-binary':bad['runs'][0]['binary_sha256']='0'*64
        elif kind=='missing-binary':bad.pop('binary_sha256')
        else:bad['build_fingerprint']='0'*64
        m.RESULT.write_text(json.dumps(bad))
        try:m.check()
        except (ValueError,KeyError):pass
        else:raise SystemExit('FAIL archive accepted invalid build metadata')
m.RESULT=original;m.check();print(f'PASS CPU1 backlog2 archive: {len(cases)+8} adversarial variants rejected')
