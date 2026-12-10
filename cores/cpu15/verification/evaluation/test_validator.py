#!/usr/bin/env python3
"""Semantic negative controls for the published finite evaluation validator."""
from __future__ import annotations
import copy
import hashlib
import importlib.util
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile

BASE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location('cpu15_evaluation_validator',BASE/'run.py')
validator=importlib.util.module_from_spec(spec)
spec.loader.exec_module(validator)

def sha(data):return hashlib.sha256(data).hexdigest()

def main():
    validator.validate()
    original=json.loads((BASE/'evidence.json').read_text())
    with zipfile.ZipFile(BASE/'evidence-run.zip') as archive:
        payload={name:archive.read(name) for name in archive.namelist() if name!='evidence.json'}
    healthy=next(i for i,row in enumerate(original['runs']) if not row['negative'])
    mutant=next(i for i,row in enumerate(original['runs']) if row['negative'])

    def missing_case(record,members):
        row=record['runs'][healthy];path=row['execution']['log']
        lines=members[path].decode().splitlines()
        index=next(i for i,line in enumerate(lines) if line.startswith('CPU15_EVAL_CASE '))
        del lines[index];members[path]=('\n'.join(lines)+'\n').encode()
        row['execution']['sha256']=sha(members[path])

    def changed_trace(record,members):
        row=record['runs'][healthy];path=row['trace']
        lines=members[path].decode().splitlines()
        lines[0]=lines[0][:-1]+('1' if lines[0][-1]=='0' else '0')
        members[path]=('\n'.join(lines)+'\n').encode();row['trace_sha256']=sha(members[path])
        row['product']['trace_sha256']=sha(members[path])

    def invented_measurement(record,members):
        record['runs'][healthy]['product']['cases'][0]['cycles']+=1

    def changed_configuration(record,members):
        record['builds'][0]['identity']['parameters']['VP_THRESHOLD']=7

    def mutant_pass(record,members):
        record['runs'][mutant]['execution']['exit_code']=0

    def wrong_fatal(record,members):
        row=record['runs'][mutant];path=row['execution']['log']
        members[path]=members[path].replace(b'CPU15_EVAL_VALUE_REPLAY',b'UNRELATED_NATIVE_FAILURE')
        row['execution']['sha256']=sha(members[path])

    def missing_source(record,members):
        record['source_hashes'].pop(next(iter(record['source_hashes'])))

    controls=(missing_case,changed_trace,invented_measurement,changed_configuration,
              mutant_pass,wrong_fatal,missing_source)
    for control in controls:
        record=copy.deepcopy(original);members=payload.copy();control(record,members)
        record['member_sha256']={name:sha(data) for name,data in sorted(members.items())}
        with tempfile.TemporaryDirectory(prefix='cpu15-evaluation-validator-') as temporary:
            directory=Path(temporary)
            for name in ('measurements.json','RESULTS.md'):shutil.copy2(BASE/name,directory/name)
            encoded=(json.dumps(record,indent=2,sort_keys=True)+'\n').encode()
            (directory/'evidence.json').write_bytes(encoded)
            with zipfile.ZipFile(directory/'evidence-run.zip','w',zipfile.ZIP_DEFLATED,compresslevel=1) as archive:
                archive.writestr('evidence.json',encoded)
                for name,data in members.items():archive.writestr(name,data)
            validator.BASE=directory;validator.CERT=directory/'evidence.json';validator.ARCHIVE=directory/'evidence-run.zip'
            try:validator.validate()
            except (ValueError,KeyError,OSError) as error:
                print('CPU15_EVAL_CONTROL_REJECT '+control.__name__+' '+str(error))
            else:raise AssertionError('Validator accepted '+control.__name__)
    # A moved source-only checkout must not need the original compiler cache.
    with tempfile.TemporaryDirectory(prefix='cpu15-evaluation-relocation-') as temporary:
        root=Path(temporary)
        inputs=set(original['source_hashes'])
        for name in ('evidence.json','evidence-run.zip','measurements.json','RESULTS.md'):
            inputs.add(str((BASE/name).relative_to(validator.ROOT)))
        for name in inputs:
            destination=root/name;destination.parent.mkdir(parents=True,exist_ok=True)
            shutil.copy2(validator.ROOT/name,destination)
        script=root/Path(__file__).relative_to(validator.ROOT).parent/'run.py'
        result=subprocess.run([sys.executable,str(script),'validate'],cwd=root,
            stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        if result.returncode or 'CPU15_EVAL_VALIDATE_PASS ' not in result.stdout:
            raise AssertionError('Relocated source-only validation failed: '+result.stdout)
        print('CPU15_EVAL_RELOCATED_SOURCE_ONLY_PASS')
    print('CPU15_EVAL_VALIDATOR_CONTROLS_PASS controls='+str(len(controls)))

if __name__=='__main__':main()
