#!/usr/bin/env python3
"""Revalidate and index CPU15's finite campaigns without granting graduation."""
from __future__ import annotations
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[4]
BASE = Path(__file__).resolve().parent
OUTPUT = BASE / 'evidence.json'
CAMPAIGNS = (
    ('recovery', 'integrated_warm_reset'),
    ('trigger-completion', 'integrated_trigger_states'),
    ('prediction-completion', 'integrated_prediction_consumers'),
    ('explorer-completion', 'actual_explorer_poison_and_bytes'),
    ('control-completion', 'architectural_boundary_controls'),
    ('adapter-pressure', 'actual_adapter_bounded_provider_pressure'),
    ('formal-adapter', 'bounded_actual_adapter_safety'),
    ('policy-completion', 'integrated_privileged_prediction_policy'),
    ('confidence', 'integrated_confidence_capacity_threshold_matrix'),
    ('policy-uvm', 'architectural_uvm_and_inherited_policy_core'),
    ('policy-recovery', 'policy_core_warm_reset_and_prediction_ownership'),
    ('evaluation', 'policy_core_workload_ablations_and_parameter_sweeps'),
)

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load(path):
    return json.loads(path.read_text())

def collect(execute=True):
    rows = []
    if execute:
        subprocess.run([sys.executable, str(BASE/'inherited/run.py'), 'validate'], cwd=ROOT, check=True)
    for directory, scope in CAMPAIGNS:
        base = BASE.parent / directory
        certificate, archive = base/'evidence.json', base/'evidence-run.zip'
        if not certificate.is_file() or not archive.is_file():
            raise ValueError('Missing accepted campaign: '+directory)
        before = {str(p.relative_to(ROOT)): sha(p) for p in (certificate, archive)}
        if execute:
            subprocess.run([sys.executable, str(base/'run.py'), 'validate'], cwd=ROOT, check=True)
        if before != {str(p.relative_to(ROOT)): sha(p) for p in (certificate, archive)}:
            raise ValueError('Campaign changed during revalidation: '+directory)
        record = load(certificate)
        if record.get('status') != 'pass':
            raise ValueError('Campaign lacks a passing certificate: '+directory)
        rows.append({'id':directory, 'scope':scope, 'status':'pass',
                     'certificate':str(certificate.relative_to(ROOT)),
                     'archive':str(archive.relative_to(ROOT)), 'sha256':before})
    original = load(BASE.parent/'requirements.json')['requirements']
    remaining = load(BASE/'remaining.json')
    expected = {row['id'] for row in original}
    if {row['id'] for row in remaining['requirements']} != expected:
        raise ValueError('Current progress ledger omitted an original graduation requirement')
    if len(remaining['requirements']) != len(expected) or remaining['stage_graduation'] != 'open':
        raise ValueError('Invalid or overstated current requirement ledger')
    if any(row['status'] != 'open' or not row['remaining'] for row in remaining['requirements']):
        raise ValueError('A partial current campaign cannot close the original full-stage contract')
    protected = {str(p.relative_to(ROOT)):sha(p) for p in (
        Path(__file__),BASE/'remaining.json',BASE/'integration-boundaries.md',ROOT/'cores/cpu15/current.mk',
        BASE/'inherited/run.py',BASE/'inherited/inventory.json',BASE/'inherited/README.md')}
    return {'schema_version':1, 'cpu':15, 'status':'pass',
            'scope':'current_finite_campaign_index', 'stage_graduation':'open',
            'verification_closure':'not_claimed', 'original_requirements_open':len(expected),
            'campaigns':rows, 'source_hashes':protected,
            'inherited_obligation_inventory':'cores/cpu15/verification/current/inherited/inventory.json',
            'interpretation':'Every named campaign revalidated against its own current inputs. '
                'Counts and scopes remain separate; this index is not a CPU correctness percentage or graduation.'}

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action',choices=('report','validate','graduation'))
    args=parser.parse_args()
    if args.action=='graduation':
        remaining=load(BASE/'remaining.json')
        print('CPU15_GRADUATION_OPEN: full stage has outstanding implementation and qualification obligations.',file=sys.stderr)
        for row in remaining['requirements']:
            print(row['id']+': '+row['remaining'],file=sys.stderr)
        return 2
    current=collect()
    if args.action=='report':
        OUTPUT.write_text(json.dumps(current,indent=2,sort_keys=True)+'\n')
    elif load(OUTPUT)!=current:
        raise ValueError('Current campaign index is missing, stale or overstated')
    print('CPU15_CURRENT_'+args.action.upper()+'_PASS campaigns='+str(len(CAMPAIGNS))+' stage_graduation=open')
    return 0

if __name__=='__main__':
    try:
        sys.exit(main())
    except (ValueError,OSError,KeyError,subprocess.CalledProcessError) as exc:
        print('CPU15_CURRENT_REJECT '+str(exc),file=sys.stderr)
        sys.exit(1)
