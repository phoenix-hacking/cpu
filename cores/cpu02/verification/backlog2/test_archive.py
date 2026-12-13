#!/usr/bin/env python3
"""Reject damaged CPU2 interaction witnesses without rewriting archives."""
import importlib.util
import contextlib
import copy
import io
import json
from pathlib import Path
import re
from unittest.mock import patch

HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location('cpu02_backlog2',HERE/'run.py')
runner=importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)


def main():
    original=(HERE/'positive.log').read_text()
    runner.parse(original)
    line=next(x for x in original.splitlines() if x.startswith('CPU02_B2_ALU '))
    variants=[original.replace(line+'\n','',1),original+'\n'+line,
              original+'\n[999] %Fatal: unrelated.sv:1: failed\n',
              original+'\n%Error: unrelated\n',original.replace('CPU02_BACKLOG2_PASS','MISSING_PASS'),
              original.replace(line,line.replace('fire=1','fire=0'),1),
              original.replace(line,line.replace('stage=0','stage=9'),1),
              re.sub(r'(CPU02_B2_LOAD .*latency=1 fire=1 waits=\d+ datawait=)\d+',r'\g<1>0',original,count=1),
              original.replace('compared=88182','compared=88183'),
              re.sub(r'(PASS [^\n]+ compared=)18\b',r'\g<1>19',original,count=1).replace('compared=88182','compared=88183')]
    count=0
    for text in variants:
        try: runner.parse(text)
        except ValueError: count+=1
        else: raise SystemExit('FAIL malformed positive archive accepted')
    for name,marker in [('bad_stage','CPU02_BACKLOG2_STAGE:'),('bad_retirement','Architectural retirement mismatch')]:
        text=(HERE/f'{name}.log').read_text();runner.negative(text,marker)
        for damaged in [text+'\n%Error: unrelated\n',text+'\n[999] %Fatal: unrelated.sv:1: failed\n',
                        text.replace(marker,'UNRELATED_FAILURE'),text+'\nCPU02_BACKLOG2_PASS cells=4696 compared=999999\n',
                        text.replace(marker,'UNRELATED_FAILURE mentioning '+marker+' as text')]:
            try: runner.negative(damaged,marker)
            except ValueError: count+=1
            else: raise SystemExit('FAIL unrelated failure accepted')
    saved=json.loads(runner.REPORT.read_text())
    mutations=[]
    record=copy.deepcopy(saved);record['binary_sha256']='0'*64;mutations.append(record)
    record=copy.deepcopy(saved);record['source_hashes'].pop(next(iter(record['source_hashes'])));mutations.append(record)
    record=copy.deepcopy(saved);record['archive_sha256'].pop('build.log');mutations.append(record)
    record=copy.deepcopy(saved);record['build_inputs']['cores/cpu02/rtl/cpu02_core.sv']='0'*64;mutations.append(record)
    record=copy.deepcopy(saved);record['build_command'][record['build_command'].index('--top-module')+1]='wrong_top';mutations.append(record)
    record=copy.deepcopy(saved);record['cells'].pop(next(iter(record['cells'])));mutations.append(record)
    real_read=Path.read_text
    for record in mutations:
        def edited(path,*args,**kwargs):
            return json.dumps(record) if path==runner.REPORT else real_read(path,*args,**kwargs)
        with patch.object(Path,'read_text',edited),contextlib.redirect_stdout(io.StringIO()):
            try:runner.check()
            except ValueError:count+=1
            else:raise SystemExit('FAIL damaged campaign metadata accepted')
    print(f'PASS CPU02 backlog2 archive controls: {count} damaged witnesses rejected')


if __name__=='__main__':main()
