#!/usr/bin/env python3
"""Require rejection of semantic receipt/log changes, including rehashed evidence."""
import gzip
import importlib.util
import json
from pathlib import Path
import re
import tempfile
import zipfile

BASE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location('cpu15_policy_uvm_validation_tests',BASE/'run.py')
runner=importlib.util.module_from_spec(spec);spec.loader.exec_module(runner)

def check():
    m=runner.manifest();runner.validate(m);count=0
    tests=(('uvm-6-seed-1','wrong-seed'),('uvm-6-seed-1','missing-case'),
      ('uvm-6-seed-1','wrong-predictions'),('inherited-6-seed-1','wrong-architectural-count'),
      ('reset-6-seed-1','missing-reset'),('consumers-6-seed-1','missing-consumer'),
      ('probes-6-seed-1','missing-probe-replay'),('uvm-scoreboard-negative','wrong-negative-checker'),
      ('policy-retirement-negative','wrong-negative-checker'),('uvm-6-seed-1','wrong-command'),
      ('uvm-6-seed-1','wrong-binary'),('uvm-6-seed-1','missing-outcome'),('uvm-6-seed-1','native-error'),
      ('uvm-6-seed-1','malformed-field'),('uvm-6-seed-1','extra-field'),
      ('uvm-6-seed-1','negative-field'),('uvm-6-seed-1','misordered-begin'),
      ('uvm-6-seed-1','duplicate-summary'),('uvm-scoreboard-negative','native-error'),
      ('policy-retirement-negative','native-error'),('reset-6-seed-1','missing-reset-observation'),
      ('uvm-6-seed-1','stale-source'))
    for name,mode in tests:
        with tempfile.TemporaryDirectory(prefix='cpu15-uvm-control-') as temporary:
            root=Path(temporary)
            with zipfile.ZipFile(runner.ARCHIVE) as z:z.extractall(root)
            path=root/'build/cpu15-policy-uvm/receipts'/(name+'.json')
            row=json.loads(path.read_text());log=root/row['execution']['log'];text=log.read_text()
            if mode=='wrong-command':row['execution']['command'].append('+ALTERED=1')
            elif mode=='wrong-binary':row['binary_sha256']='0'*64
            elif mode=='stale-source':row['source_hashes'][sorted(row['source_hashes'])[0]]='0'*64
            elif mode=='missing-outcome':path.unlink()
            else:
                if mode=='wrong-seed':text=text.replace('CPU15_POLICY_UVM_BEGIN width=6 seed=1','CPU15_POLICY_UVM_BEGIN width=6 seed=2',1)
                elif mode=='missing-case':text='\n'.join(x for x in text.splitlines() if not x.startswith('CPU15_UVM_CASE profile=3 '))+'\n'
                elif mode=='wrong-predictions':text=text.replace('predictions=8 ','predictions=7 ',1)
                elif mode=='wrong-architectural-count':text=text.replace('events=8928 ','events=8927 ',1)
                elif mode=='missing-reset':text=text.replace('cases=38 ','cases=37 ',1)
                elif mode=='missing-consumer':text='\n'.join(x for x in text.splitlines() if not x.startswith('CPU15_PC_CASE case=23 '))+'\n'
                elif mode=='missing-probe-replay':text=text.replace('replays=4 ','replays=3 ',1)
                elif mode=='wrong-negative-checker':text=text.replace(row['run']['fatal_id'],'CPU15_UNRELATED_CHECKER')
                elif mode=='native-error':text+='\n%Error: unrelated native failure\n'
                elif mode in ('malformed-field','extra-field'):
                    suffix=' ignored' if mode=='malformed-field' else ' extra=1'
                    text=re.sub(r'^(UVM_INFO .*\[CPU15_POLICY_UVM_PASS\].*)$',r'\g<1>'+suffix,text,count=1,flags=re.M)
                elif mode=='negative-field':text=text.replace('predictions=8 ','predictions=-1 ',1)
                elif mode=='misordered-begin':
                    begin=next(line for line in text.splitlines() if line.startswith('CPU15_POLICY_UVM_BEGIN '))
                    text=text.replace(begin+'\n','',1)+begin+'\n'
                elif mode=='duplicate-summary':
                    summary=next(line for line in text.splitlines() if re.fullmatch(r'UVM_ERROR\s*:\s*0',line))
                    text=text.replace(summary+'\n',summary+'\n'+summary+'\n',1)
                elif mode=='missing-reset-observation':
                    text='\n'.join(line for line in text.splitlines() if not
                      (line.startswith('CPU15_POLICY_RESET_CASE ') and ' count=1 ' in line))+'\n'
                if text==log.read_text():raise AssertionError('Control was a no-op: '+mode)
                log.write_text(text);row['execution']['log_sha256']=runner.sha(log)
            if mode!='missing-outcome':path.write_text(json.dumps(row,indent=2)+'\n')
            try:runner.collect(m,root)
            except (ValueError,OSError,KeyError):count+=1
            else:raise AssertionError('Validator accepted '+mode)
    config=m['builds']['uvm-6'];row=next(x for x in m['runs'] if x['name']=='uvm-6-seed-1')
    with zipfile.ZipFile(runner.ARCHIVE) as z:
        receipt=json.loads(z.read('build/cpu15-policy-uvm/receipts/uvm-6-seed-1.json'))
        raw=gzip.decompress(z.read(receipt['coverage']['path']))
    skeleton,counters=runner.prior.cov.factor(raw)
    altered=runner.prior.cov.reconstruct(skeleton,[0]*len(counters))
    try:runner.coverage(altered,config,row,receipt['workspace'])
    except ValueError:count+=1
    else:raise AssertionError('All-zero native functional observations accepted')
    print('CPU15_POLICY_UVM_VALIDATOR_CONTROLS_PASS rejected='+str(count))

if __name__=='__main__':check()
