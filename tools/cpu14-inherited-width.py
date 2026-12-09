#!/usr/bin/env python3
"""Separate width-only supplement; canonical inherited receipts are untouched."""
from __future__ import annotations
import argparse
from collections import Counter
import importlib.util
import json
from pathlib import Path
import sys

ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('cpu14_inherited',ROOT/'tools/cpu14-inherited.py')
ir=importlib.util.module_from_spec(spec);spec.loader.exec_module(ir)
CANONICAL=ir.BASE
ir.BASE=CANONICAL/'width'
ir.MANIFEST=ir.BASE/'sources.json'
ir.BUILD=ROOT/'build/cpu14-inherited-width'

def prepare():
    canonical=ir.read(CANONICAL/'sources.json');original=ir.read(ir.ORIGIN)
    config=json.loads(json.dumps(canonical['tiers']['uvm']))
    config['top']='cpu14_inherited_width_top'
    sources=config['sources']
    sources=[s for s in sources if not s.endswith('/cpu13_uvm_top.sv') and not s.endswith('/cpu13_uvm_harness.sv')]
    sources += [ir.rel(ir.BASE/'cpu14_inherited_width_harness.sv'),ir.rel(ir.BASE/'cpu14_inherited_width_pkg.sv'),ir.rel(ir.BASE/'cpu14_inherited_width_top.sv')]
    config['sources']=sources
    config['assets']=config.get('assets',[])+['tools/cpu14-inherited-width.py','tools/cpu14-inherited-width-prepare.py']
    runs=[]
    for profile in range(4):
        for seed in (1,42):
            origin=next(r for r in original['runs'] if r['name']==f'wide_straddle-seed-{seed}-f1c1').copy()
            origin['exact']={**origin.get('exact',{}),'completed_cases':2,'compared_events':196}
            run=dict(origin,name=f'width-seed-{seed}--'+ir.PROFILES[profile],profile=profile,origin_name=origin['name'],origin_contract=origin,campaign='width-supplement')
            runs.append(run)
        for kind,test,fatal in [('architecture','cpu14_width_arch_mutation_test','CPU13_ARCH_VALUE'),('operand','cpu14_width_operand_mutation_test','CPU11_LIVE_VALUE')]:
            origin={'tier':'uvm','name':'width-'+kind+'-negative','test':test,'seed':1,'fatal_id':fatal,'args':[]}
            runs.append(dict(origin,name=origin['name']+'--'+ir.PROFILES[profile],profile=profile,origin_name=None,origin_contract=origin,campaign='width-negative'))
    value={'schema_version':1,'cpu':14,'scope':'Separate external-input width supplement using the original two 98-record wide-straddle programs per positive run. It does not replace canonical runs.','origin_sha256':ir.sha(ir.ORIGIN),'coverage_sources':canonical['coverage_sources'],'tiers':{'uvm':config},'runs':runs,'adapter_controls':[]}
    ir.dump(ir.MANIFEST,value)
    return value

def load():
    data=ir.read(ir.MANIFEST);original=ir.read(ir.ORIGIN)
    if data['origin_sha256']!=ir.sha(ir.ORIGIN):raise ir.EvidenceError('width original source manifest changed')
    if len(data['runs'])!=16 or sum(ir.is_negative(r) for r in data['runs'])!=8:raise ir.EvidenceError('width outcome inventory changed')
    return data,original

def validate_archive():
    data,original=load();out=ir.BASE/'evidence';summary=ir.read(out/'summary.json')
    if summary['manifest_sha256']!=ir.sha(ir.MANIFEST) or summary['origin_manifest_sha256']!=ir.sha(ir.ORIGIN):raise ir.EvidenceError('width archive manifest identity changed')
    if [r['name'] for r in summary['runs']]!=[r['name'] for r in data['runs']]:raise ir.EvidenceError('width archive inventory incomplete')
    receipt=summary['builds']['uvm'];config=data['tiers']['uvm']
    if receipt!=ir.read(out/'builds/uvm.build.json') or receipt['inputs']['configuration']!=config or receipt['build_fingerprint']!=ir.fingerprint(receipt['inputs']):raise ir.EvidenceError('width archived build identity changed')
    for path,digest in receipt['inputs']['source_hashes'].items():
        if ir.sha(ROOT/path)!=digest:raise ir.EvidenceError('width archived source changed: '+path)
    totals={p:{k:Counter() for k in ('ordinary','ignore','illegal')} for p in range(4)};native=Counter();indexes={}
    for run,stored in zip(data['runs'],summary['runs']):
        record=ir.validate_one(data,original,run,config,receipt,coverage=False,archive_root=out)
        if record!=stored:raise ir.EvidenceError('width summary/receipt mismatch')
        if record['coverage']:
            coverage=record['coverage'];skeleton,values=ir.cov.load(coverage,ROOT);key=coverage['skeleton_sha256']
            if key not in indexes:indexes[key]=ir.cov.functional_index(skeleton,set(data['coverage_sources']),ROOT)
            bins=ir.cov.functional_counts(indexes[key],values)
            for kind in bins:totals[run['profile']][kind].update(bins[kind])
            native['databases']+=1;native['counters']+=coverage['counter_count'];native['zero_counters']+=coverage['zero_counters'];native['raw_bytes']+=coverage['raw_bytes']
    expected={'executions':16,'positive':8,'negative':8,'canonical_origin_outcomes':2,'native_coverage':dict(native),'native_parser_audited_templates':sorted(indexes)}
    if summary['summary']!=expected:raise ir.EvidenceError('width archive totals changed')
    for p,kinds in totals.items():
        for kind,counts in kinds.items():
            wanted={'defined':len(counts),'hit':sum(v>0 for v in counts.values()),'unhit':sorted(n for n,v in counts.items() if v==0),'counts':dict(sorted(counts.items()))}
            if summary['functional'][ir.PROFILES[p]][kind]!=wanted:raise ir.EvidenceError('width archive functional bins changed')
    return summary

def compute_union(canonical,supplemental):
    result={'schema_version':1,'cpu':14,'canonical_summary_sha256':ir.sha(CANONICAL/'evidence/summary.json'),'supplemental_summary_sha256':ir.sha(ir.BASE/'evidence/summary.json'),'scope':'Explicit union of unchanged canonical inherited campaign and separately compiled external-input width supplement','profiles':{}}
    for profile in ir.PROFILES:
        result['profiles'][profile]={}
        for kind in ('ordinary','ignore','illegal'):
            first=canonical['functional'][profile][kind]['counts'];second=supplemental['functional'][profile][kind]['counts']
            if set(first)!=set(second):raise ir.EvidenceError('canonical/width functional bin definitions differ')
            combined={name:first[name]+second[name] for name in first}
            result['profiles'][profile][kind]={'defined':len(combined),'hit':sum(v>0 for v in combined.values()),'canonical_hit':sum(v>0 for v in first.values()),'supplemental_hit':sum(v>0 for v in second.values()),'unhit':sorted(n for n,v in combined.items() if v==0),'counts':combined}
        ordinary=result['profiles'][profile]['ordinary']
        if ordinary['defined']!=144 or ordinary['hit']!=144:raise ir.EvidenceError('width supplement has not closed all 144 defined ordinary bins')
        if any(result['profiles'][profile]['illegal']['counts'].values()):raise ir.EvidenceError('illegal native bin in positive union')
    return result

def union():
    canonical=ir.read(CANONICAL/'evidence/summary.json')
    result=compute_union(canonical,validate_archive())
    ir.dump(CANONICAL/'evidence/coverage-union.json',result)
    return result

def validate_union(canonical=None,supplemental=None):
    """Read-only union validation; accept already fully validated summaries.

    Passing neither summary performs both complete archive-only validations.
    A parent graduation validator can supply the returned validated summaries
    to avoid reconstructing the same complete raw databases a second time.
    """
    if canonical is None:
        spec=importlib.util.spec_from_file_location('cpu14_inherited_canonical_validation',ROOT/'tools/cpu14-inherited.py')
        verifier=importlib.util.module_from_spec(spec);spec.loader.exec_module(verifier)
        canonical=verifier.validate_archive()
    if supplemental is None:supplemental=validate_archive()
    expected=compute_union(canonical,supplemental)
    if ir.read(CANONICAL/'evidence/coverage-union.json')!=expected:
        raise ir.EvidenceError('stored canonical/supplemental coverage union differs from validated native bins')
    return expected

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['prepare','build','run','regress','archive','validate-archive','union','validate-union'])
    p.add_argument('--jobs',type=int,default=1);p.add_argument('--profile',type=int);p.add_argument('--resume',action='store_true');p.add_argument('--keep-generated',action='store_true')
    p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));p.add_argument('--uvm-home',default=str(ROOT/'.tools/uvm'))
    args=p.parse_args()
    if args.action=='prepare':prepare();return
    if args.action=='validate-archive':print(json.dumps(validate_archive()['summary'],indent=2));return
    if args.action=='validate-union':print(json.dumps({p:{k:{n:x for n,x in v.items() if n!='counts'} for k,v in kinds.items()} for p,kinds in validate_union()['profiles'].items()},indent=2));return
    if args.action=='union':print(json.dumps({p:v['ordinary']|{'counts':None} for p,v in union()['profiles'].items()},indent=2));return
    data,original=load();config=data['tiers']['uvm']
    if args.action in {'build','regress'}:ir.build(config,args)
    if args.action=='build':return
    runs=[r for r in data['runs'] if args.profile is None or r['profile']==args.profile]
    if args.action=='archive':ir.report(data,original,runs,archive=True);return
    receipt=ir.check_build(config,args)
    for run in runs:ir.run_one(data,original,run,config,receipt,args.resume)

if __name__=='__main__':
    try:main()
    except (OSError,ValueError,KeyError) as error:print('CPU14 inherited width evidence error:',error,file=sys.stderr);sys.exit(1)
