#!/usr/bin/env python3
"""Require source, execution and cell corruption to fail the backlog3 gate."""
from __future__ import annotations
import copy
import importlib.util
import json
from pathlib import Path
import shutil
import tempfile

ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('backend3_archive',ROOT/'tools/cpu08-10-backlog3.py')
campaign=importlib.util.module_from_spec(spec);spec.loader.exec_module(campaign)


def rejected(cpu,record,label):
    try:campaign.validate(cpu,record)
    except (ValueError,OSError,KeyError,TypeError):return
    raise AssertionError(f'CPU{cpu} accepted corrupted {label}')


def resign_artifacts(record):
    for row in record['rows']:
        receipt_path=campaign.ROOT/row['receipt']
        receipt=json.loads(receipt_path.read_text())
        receipt['log_sha256']=campaign.digest(campaign.ROOT/row['log'])
        receipt_path.write_text(json.dumps(receipt,indent=2,sort_keys=True)+'\n')
    record['artifact_hashes']={name:campaign.digest(campaign.ROOT/name) for name in record['artifact_hashes']}


def drop_first_cell(text,prefix):
    lines=text.splitlines();index=next(i for i,line in enumerate(lines) if line.startswith(prefix))
    del lines[index]
    return '\n'.join(lines)+'\n'


def main():
    count=0
    for cpu in (8,9,10):
        original=json.loads((ROOT/f'cores/cpu{cpu:02}/verification/backlog3/results.json').read_text())
        campaign.validate(cpu,original)
        def record_case(label,edit):
            nonlocal count
            damaged=copy.deepcopy(original);edit(damaged);rejected(cpu,damaged,label);count+=1
        record_case('missing source',lambda r:r['source_hashes'].pop(next(iter(r['source_hashes']))))
        record_case('missing artifact',lambda r:r['artifact_hashes'].pop(next(iter(r['artifact_hashes']))))
        record_case('missing run',lambda r:r['rows'].pop())
        record_case('wrong scope',lambda r:r.update(scope='full ISA proof'))
        record_case('foreign requirement',lambda r:r['requirements'].append(f'CPU{cpu:02}-G008'))
        record_case('missing cell',lambda r:r['cells'].pop(next(iter(r['cells']))))
        record_case('zero cell',lambda r:r['cells'].__setitem__(next(iter(r['cells'])),0))
        record_case('false total',lambda r:r.update(defined=r['defined']+1))
        record_case('positive failure',lambda r:r['rows'][0].update(exit_code=1))
        record_case('wrong command',lambda r:r['rows'][0]['command'].append('+MUTATE=hidden'))
        record_case('negative positive coverage',lambda r:r['rows'][1]['cells'].update(forged=1))
        record_case('hidden unhit',lambda r:r['unhit'].append('unexecuted-cell'))
        with tempfile.TemporaryDirectory(prefix='cpu-backlog3-archive-') as location:
            sandbox=Path(location)
            files=set(original['source_hashes'])|set(original['artifact_hashes'])
            for name in files:
                target=sandbox/name;target.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(ROOT/name,target)
            campaign.ROOT=sandbox
            try:
                campaign.validate(cpu,original)
                # Re-sign all changed raw artifacts. Rejection must therefore
                # come from parsing the actual result, not just a stale hash.
                def raw_case(label,index,edit):
                    nonlocal count
                    damaged=copy.deepcopy(original);path=sandbox/damaged['rows'][index]['log'];prior=path.read_text()
                    path.write_text(edit(prior));resign_artifacts(damaged)
                    rejected(cpu,damaged,label);count+=1
                    for name in original['artifact_hashes']:shutil.copyfile(ROOT/name,sandbox/name)
                prefix=f'CPU{cpu:02}_BACKLOG3_CELL '
                raw_case('deleted observed cell',0,lambda s:drop_first_cell(s,prefix))
                raw_case('duplicated observed cell',0,lambda s:s+next(line for line in s.splitlines() if line.startswith(prefix))+'\n')
                raw_case('missing normal completion',0,lambda s:'\n'.join(line for line in s.splitlines() if 'Verilog $finish' not in line)+'\n')
                raw_case('unrelated negative failure',1,lambda s:s.replace('B3_TRAP','B3_UNRELATED'))
                raw_case('fabricated success in negative',1,lambda s:s+f'CPU{cpu:02}_BACKLOG3_PASS cells=1\n')
                rtl=next(name for name in original['source_hashes'] if name.endswith(f'cpu{cpu:02}_backend.sv'))
                (sandbox/rtl).write_text((sandbox/rtl).read_text()+'\n// changed\n')
                rejected(cpu,original,'modified production source');count+=1
            finally:campaign.ROOT=ROOT
    print(f'PASS CPU8-10 backlog3 adversarial archive checks={count}')


if __name__=='__main__':main()
