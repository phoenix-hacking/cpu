#!/usr/bin/env python3
"""Assemble the explicit policy compilation and observation contracts."""
import argparse
import json
from pathlib import Path
BASE=Path(__file__).resolve().parent
ROOT=BASE.parents[3]
def read(path):return json.loads(path.read_text())
def relative(path):return path.relative_to(ROOT).as_posix()
def expected():
    control=read(BASE/'control-config.json');runahead=read(BASE/'runahead/config.json')
    production='cores/cpu15/rtl/policy_integrated/'
    builds={'control':control,'runahead':runahead,
      'csr-offer-write':{'base':'control','mutation':{'source':production+'cpu15_policy_csr.sv',
        'old':'else if(policy_debug_o.write_commit)begin',
        'new':'else if(custom_csr&&write_i&&!illegal_o)begin',
        'fatal_id':'CPU15_POLICY_STATE_AFTER_RETIREMENT'}},
      'domain-zero-training':{'base':'control','mutation':{'source':production+'cpu15_policy_prediction_control.sv',
        'old':'.train_domain_i(domain_i)', 'new':'.train_domain_i(16\'b0)',
        'fatal_id':'CPU15_POLICY_LOOKUP_HISTORY'}}}
    sources=[p for p in control['sources'] if '/rtl/' in p and '/cpu06/' not in p]
    runs=[{'name':name+'-seed-'+str(seed),'build':name,'seed':seed}
          for name in ('control','runahead') for seed in (1,42)]
    runs += [{'name':name,'build':name,'seed':1,'fatal_id':builds[name]['mutation']['fatal_id']}
             for name in ('csr-offer-write','domain-zero-training')]
    inputs=[relative(BASE/name) for name in ('README.md','prepare.py','test_runner.py','test_archive.py',
       'control-config.json','control-inventory.json','origins.json',
       'runahead/config.json','runahead/native-inventory.json','runahead/origins.json','runahead/README.md')]
    inputs.append(production+'README.md')
    manifest={'schema_version':1,'cpu':15,'wave':5,'scope':'integrated_privileged_prediction_policy',
       'stage_graduation':'open','verification_closure':'not_claimed',
       'functional_inventory':relative(BASE/'coverage-inventory.json'),'evidence_inputs':inputs,
       'builds':builds,'runs':runs,'lint':[{'name':'policy-core-'+str(width),'top':'cpu15_policy_core',
           'sources':sources,'parameters':{'WIDTH':width}} for width in (4,6)]}
    inventory={'schema_version':1,'cpu':15,'wave':5,'builds':{
        'control':read(BASE/'control-inventory.json'),'runahead':read(BASE/'runahead/native-inventory.json')}}
    return manifest,inventory
if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--check',action='store_true');args=parser.parse_args()
    for name,content in zip(('sources.json','coverage-inventory.json'),expected()):
        path=BASE/name
        if args.check:
            if read(path)!=content:raise SystemExit('Changed generated policy contract: '+name)
        else:path.write_text(json.dumps(content,indent=2)+'\n')
