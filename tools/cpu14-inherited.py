#!/usr/bin/env python3
"""Execute all 751 CPU13 contracts against the declared CPU14 mapping.

The original CPU13 validator, ISA model, programs and exact negative identities
remain authoritative. This runner adds source/binary/run provenance and a fully
lossless native coverage archive; it is not an instruction or memory model.
"""
from __future__ import annotations
import argparse
from collections import Counter
from datetime import datetime,timezone
import fnmatch
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import resource
import shutil
import subprocess
import sys
import tempfile

import cpu13 as oracle
from cpu13_evidence import EvidenceError,_tool_info

ROOT=Path(__file__).resolve().parents[1]
THIS=Path(__file__).resolve()
BASE=ROOT/'cores/cpu14/verification/inherited'
BUILD=ROOT/'build/cpu14-inherited'
MANIFEST=BASE/'sources.json'
ORIGIN=ROOT/'cores/cpu14/verification/inherited/original-contract.json'
PROFILES=['centralized','banked','clustered','steered']

def module(name,file):
    spec=importlib.util.spec_from_file_location(name,ROOT/'tools'/file)
    value=importlib.util.module_from_spec(spec);spec.loader.exec_module(value);return value

cov=module('cpu14_inherited_coverage','cpu14-inherited-coverage.py')

def sha(path):
    with Path(path).open('rb') as stream:return hashlib.file_digest(stream,'sha256').hexdigest()

def fingerprint(value):return hashlib.sha256(json.dumps(value,sort_keys=True,separators=(',',':')).encode()).hexdigest()

def rel(path):
    path=Path(path).absolute()
    try:return path.relative_to(ROOT).as_posix()
    except ValueError:return str(path)

def dump(path,value):
    path.parent.mkdir(parents=True,exist_ok=True)
    temporary=path.with_suffix(path.suffix+'.tmp')
    temporary.write_text(json.dumps(value,sort_keys=True,indent=2)+'\n');temporary.replace(path)

def read(path):return json.loads(Path(path).read_text())

def now():return datetime.now(timezone.utc).isoformat()

def is_negative(run):return bool(run.get('fatal_id') or run.get('standalone_fatal'))

def create_manifest():
    original=read(ORIGIN)
    mapping=read(BASE/'adapters/mapping.json')
    q=read(ROOT/'cores/cpu14/verification/wave3-sources.json')
    core_sources=[s for s in q['tiers']['core']['sources'] if '/rtl/' in s]
    core_sources=[s.replace('/cpu14_lsq_wave2.sv','/cpu14_lsq_bounded.sv').replace('/cpu14_memory_pipeline.sv','/cpu14_memory_pipeline_bounded.sv') for s in core_sources]
    for extra in ('cores/cpu14/rtl/cpu14_banked_dcache.sv','cores/cpu14/rtl/cpu14_dtlb.sv'):
        if extra not in core_sources:core_sources.insert(core_sources.index('cores/cpu14/rtl/cpu14_qualified_core.sv'),extra)
    backend_sources=[s for s in q['tiers']['uvm']['sources'] if '/rtl/' in s]
    tiers={};runs=[];changed=[]
    for name,config in original['tiers'].items():
        has_core=any(s.endswith('/cpu13_core.sv') for s in config['sources'])
        has_backend=any(s.endswith('/cpu13_backend.sv') for s in config['sources'])
        affected=has_core or has_backend
        if affected:changed.append(name)
        c=dict(config)
        if has_core:
            extra=[s for s in config['sources'] if '/rtl/' not in s or s.startswith('cores/cpu06/rtl/') or s.endswith('/cpu13_smp.sv')]
            c['sources']=core_sources+[mapping['cores/cpu13/rtl/cpu13_core.sv']]+[mapping.get(s,s) for s in extra]
        elif has_backend:
            extras=[s for s in config['sources'] if re.sub(r'^cores/cpu[0-9]{2}/', 'cores/cpu14/', s) not in backend_sources and not s.endswith('/cpu13_backend.sv')]
            c['sources']=backend_sources+[mapping['cores/cpu13/rtl/cpu13_backend.sv']]+[mapping.get(s,s) for s in extras]
        else:c['sources']=[mapping.get(s,s) if s.endswith('/cpu11_lsq_tb.sv') else s for s in config['sources']]
        # Translate the frozen contract to local copies before de-duplication.
        for key in ('sources', 'assets', 'includes'):
            if key in c:
                c[key] = list(dict.fromkeys(re.sub(r'^cores/cpu[0-9]{2}/', 'cores/cpu14/', path)
                                              for path in c[key]))

        c['build_group']='fast' if name=='inherited' else name
        if name=='inherited':
            c['sources']=[s.replace('/cpu13_inherited_tb.sv','/cpu13_tb.sv') for s in c['sources']]
            c['top']='cpu13_tb'
        c['mapped_actual_path']='qualified_core' if has_core else ('qualified_backend' if has_backend else 'unchanged_isolated_component')
        c['profile_instances']=2 if name in {'smp','soc'} else (1 if affected else 0)
        tiers[name]=c
    for origin in original['runs']:
        for profile in (range(4) if origin['tier'] in changed else [None]):
            run=dict(origin)
            run['origin_name']=origin['name'];run['origin_contract']=origin
            run['profile']=profile
            run['name']=origin['name']+('' if profile is None else '--'+PROFILES[profile])
            run['campaign']='canonical'
            runs.append(run)
    assert len(original['runs'])==751 and len(runs)==2419
    assert sum(is_negative(r) for r in runs)==129
    supplements=[]
    for profile in range(4):
        for tag,fatal in [('external','CPU11_LIVE_VALUE'),('internal','CPU14_INHERITED_FUSION_INTERNAL_OWNER')]:
            origin={'tier':'uvm','name':f'adapter-{tag}-negative','test':f'cpu14_inherited_{tag}_mutation_test','seed':1,'fatal_id':fatal,'args':[]}
            supplements.append(dict(origin,name=origin['name']+'--'+PROFILES[profile],profile=profile,campaign='adapter-negative',origin_contract=origin,origin_name=None))
    result={'schema_version':1,'cpu':14,'origin_manifest':rel(ORIGIN),'origin_sha256':sha(ORIGIN),
            'canonical_origin_outcomes':751,'canonical_outcomes':2419,'canonical_positive':2290,'canonical_negative':129,
            'profiles':[{'id':i,'name':n,'mode':min(i,2),'steering':int(i==3),'read_ports':2,'core_write_ports':2,'core_predictive_enable':1,'backend_compat_write_ports':1,'backend_compat_predictive_enable':0,'remote_ports':2,'local_latency':1,'remote_latency':2} for i,n in enumerate(PROFILES)],
            'coverage_sources':[mapping[s] for s in original['coverage_sources']],
            'tiers':tiers,'runs':runs,'adapter_controls':supplements,
            'scope':'All original outcome contracts and checker gates retained; actual changed CPU14 core/backend paths run in four delivery profiles; isolated component contracts run once.'}
    dump(MANIFEST,result)
    return result

def manifest():
    value=read(MANIFEST)
    if value['origin_sha256']!=sha(ORIGIN):raise EvidenceError('original CPU13 contract manifest changed')
    original=read(ORIGIN)
    origins={r['name']:r for r in original['runs']}
    seen=Counter()
    for run in value['runs']:
        if run['origin_contract']!=origins.get(run['origin_name']):raise EvidenceError('inherited origin contract changed')
        seen[run['origin_name']]+=1
    if set(seen)!=set(origins) or len(value['runs'])!=2419 or sum(is_negative(r) for r in value['runs'])!=129:
        raise EvidenceError('incomplete inherited origin inventory')
    for name,count in seen.items():
        affected=value['tiers'][origins[name]['tier']]['profile_instances']>0
        if count!=(4 if affected else 1):raise EvidenceError('wrong inherited path/profile multiplicity')
    return value,original

def source_files(config):
    paths={ROOT/s for s in config['sources']}
    paths|={ROOT/s for s in config.get('includes',[])}
    for pattern in config.get('assets',[]):paths.update(p for p in ROOT.glob(pattern) if p.is_file())
    # Include literal SV include dependencies recursively; UVM files are pinned
    # separately to the archive and verified tree below.
    pending=list(paths)
    while pending:
        path=pending.pop()
        if path.suffix not in {'.sv','.svh'}:continue
        for included in re.findall(r'`include\s+"([^"]+)"',path.read_text()):
            if included=='uvm_macros.svh':continue
            candidates=[path.parent/included,ROOT/included,ROOT/'cores/cpu14'/included]
            found=next((p for p in candidates if p.is_file()),None)
            if found is None:raise EvidenceError(f'unresolved testbench include {included}')
            if found not in paths:paths.add(found);pending.append(found)
    return sorted(paths)

def source_snapshot(config,args):
    paths=source_files(config)
    inputs={'configuration':config,'source_hashes':{rel(p):sha(p) for p in paths},'origin_sha256':sha(ORIGIN),'tool':_tool_info(args.verilator)}
    if config['build_group']=='uvm':
        uvm=Path(args.uvm_home).absolute()
        inputs['uvm_sources']={rel(p):sha(p) for p in sorted((uvm/'src').rglob('*')) if p.is_file()}
        inputs['uvm_archive_sha256']=sha(ROOT/'third_party/accellera/uvm-2020.3.2.tar.gz')
    return inputs

def execute(command,log,timeout=7200):
    log.parent.mkdir(parents=True,exist_ok=True)
    def prepare():resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    with log.open('w') as out:
        try:return subprocess.run(command,cwd=ROOT,stdout=out,stderr=subprocess.STDOUT,timeout=timeout,preexec_fn=prepare).returncode
        except subprocess.TimeoutExpired:raise EvidenceError(f'timeout: {rel(log)}')

def binary_for(config):return BUILD/'bin'/config['build_group']/('V'+config['top'])

def check_build(config,args=None):
    binary=binary_for(config);receipt=read(Path(str(binary)+'.build.json'))
    if receipt['status']!='built' or sha(binary)!=receipt['binary_sha256'] or fingerprint(receipt['inputs'])!=receipt['build_fingerprint']:
        raise EvidenceError('binary/build receipt mismatch')
    if receipt['inputs']['configuration']!=config:raise EvidenceError('build configuration changed')
    for path,digest in receipt['inputs']['source_hashes'].items():
        if sha(ROOT/path)!=digest:raise EvidenceError(f'build input changed: {path}')
    if receipt['inputs']['origin_sha256']!=sha(ORIGIN):raise EvidenceError('build origin changed')
    if args is not None and receipt['inputs']!=source_snapshot(config,args):raise EvidenceError('build/tool/UVM inputs changed')
    return receipt

def build(config,args):
    # Shared fast/inherited campaign has the same top/sources/oracles; receipt
    # configuration is normalized to its actual compiled group.
    try:
        receipt=check_build(config,args)
        print('REUSE',config['build_group'],receipt['build_fingerprint'][:12],flush=True)
        return binary_for(config)
    except (OSError,ValueError,KeyError):pass
    binary=binary_for(config);binary.parent.mkdir(parents=True,exist_ok=True)
    inputs=source_snapshot(config,args)
    work=BUILD/'generated'/config['build_group'];work.mkdir(parents=True,exist_ok=True)
    command=[args.verilator,'--cc','--exe','--main','--output-split-cfuncs','500','--timing','--assert','-j',str(args.jobs)]
    if config['build_group']=='uvm':
        uvm=Path(args.uvm_home).absolute()
        command+=['--coverage','--trace','--output-groups','64','--output-groups-size','33554432','-MAKEFLAGS','OPT_FAST=-O0 OPT_SLOW=-O0','-Wno-fatal','-Wno-lint','-Wno-style','-Wno-TIMESCALEMOD','+define+UVM_NO_DPI','+incdir+'+str(uvm/'src'),str(uvm/'src/uvm_pkg.sv')]
    else:
        command+=['--output-groups','16','--output-groups-size','8388608','-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY']
    command += [f'-G{k}={v}' for k,v in config.get('parameters',{}).items()]
    command += config['sources']+['--top-module',config['top'],'--Mdir',rel(work),'-o',str(binary)]
    log=BUILD/'build-logs'/(config['build_group']+'-generate.log')
    print('BUILD',config['build_group'],flush=True)
    if execute(command,log,3600):raise EvidenceError('Verilator generation failed:\n'+oracle.tail(log))
    link=oracle.staged_link_command(work,config['top'],args.jobs)
    link_log=BUILD/'build-logs'/(config['build_group']+'-link.log')
    if execute(link,link_log):raise EvidenceError('C++ link failed:\n'+oracle.tail(link_log))
    if inputs!=source_snapshot(config,args):raise EvidenceError('build inputs changed during compilation')
    receipt={'schema_version':1,'status':'built','built_at':now(),'inputs':inputs,'build_fingerprint':fingerprint(inputs),'binary':rel(binary),'binary_sha256':sha(binary),'generation_command':command,'link_command':link,'generation_log':rel(log),'generation_log_sha256':sha(log),'link_log':rel(link_log),'link_log_sha256':sha(link_log)}
    dump(Path(str(binary)+'.build.json'),receipt)
    if not args.keep_generated:shutil.rmtree(work)
    return binary

def normalized_config(data,tier):
    if tier=='inherited':tier='fast'
    return data['tiers'][tier]

def command_for(run,binary,coverage=None):
    command=[rel(binary),*run.get('args',[])]
    if run['profile'] is not None:command.append(f"+CPU14_PROFILE={run['profile']}")
    if run['tier']=='uvm':
        command += [f"+UVM_TESTNAME={run['test']}",'+UVM_NO_RELNOTES',f"+verilator+seed+{run['seed']}"]
        if coverage is not None:command.append('+verilator+coverage+file+'+rel(coverage))
    return command

def validate_log(original,run,text,status,instances):
    # No acceptance limit or fatal identifier is weakened by CPU14 adaptation.
    observed=oracle.validate_log(original,run['origin_contract'],text,status)
    profiles=re.findall(r'^CPU14_INHERITED_PROFILE profile=([0-3]) width=([0-9]+)$',text,re.M)
    if len(profiles)!=instances or any(int(p)!=run['profile'] for p,w in profiles):
        raise EvidenceError('run did not execute its declared actual CPU14 profile instances')
    if run['tier'] not in {'unit','backend-matrix','fusion-backend'} and any(int(w)!=6 for p,w in profiles):
        raise EvidenceError('actual CPU14 full-core path did not expose six lanes')
    return observed

def run_one(data,original,run,config,build_record,resume=False):
    log=BUILD/'results'/(run['name']+'.log');side=Path(str(log)+'.run.json')
    if resume:
        try:
            validate_one(data,original,run,config,build_record)
            print('REUSE RUN',run['name'],flush=True);return
        except (OSError,ValueError,KeyError):pass
    side.unlink(missing_ok=True)
    raw_path=BUILD/'raw'/(run['name']+'.dat') if run['tier']=='uvm' and not is_negative(run) else None
    if raw_path:raw_path.parent.mkdir(parents=True,exist_ok=True);raw_path.unlink(missing_ok=True)
    command=command_for(run,binary_for(config),raw_path)
    status=execute(command,log,run.get('timeout_seconds',1800))
    try:observations=validate_log(original,run,log.read_text(),status,config['profile_instances'])
    except Exception:
        print(oracle.tail(log),file=sys.stderr);raise
    record={'schema_version':1,'name':run['name'],'campaign':run['campaign'],'origin_name':run['origin_name'],'origin_contract_sha256':fingerprint(run['origin_contract']),'profile':run['profile'],'status':status,'result':'expected_failure' if is_negative(run) else 'pass','command':command,'completed_at':now(),'log':rel(log),'log_sha256':sha(log),'build_fingerprint':build_record['build_fingerprint'],'binary_sha256':build_record['binary_sha256'],'runner_hashes':{rel(p):sha(p) for p in [THIS,ROOT/'tools/cpu13.py',ROOT/'tools/cpu13_evidence.py',ROOT/'tools/cpu14-inherited-coverage.py']},'observations':observations,'coverage':None}
    if raw_path:
        if not raw_path.exists():raise EvidenceError('native simulator omitted coverage database')
        archive=cov.save(raw_path.read_bytes(),BUILD/'coverage',run['name'])
        archive['template']=rel(archive['template']);archive['counters']=rel(archive['counters'])
        record['coverage']=archive
        raw_path.unlink()
    dump(side,record)
    print('PASS',run['name'],flush=True)

def validate_one(data,original,run,config,build_record,coverage=True,archive_root=None):
    log=BUILD/'results'/(run['name']+'.log');side=Path(str(log)+'.run.json')
    if archive_root is not None:
        log=archive_root/'logs'/(run['name']+'.log');side=archive_root/'receipts'/(run['name']+'.run.json')
    record=read(side)
    raw=BUILD/'raw'/(run['name']+'.dat') if run['tier']=='uvm' and not is_negative(run) else None
    if record['command']!=command_for(run,binary_for(config),raw) or record['profile']!=run['profile'] or record['name']!=run['name']:
        raise EvidenceError('exact run command/profile/name changed')
    if record['origin_contract_sha256']!=fingerprint(run['origin_contract']) or record['build_fingerprint']!=build_record['build_fingerprint'] or record['binary_sha256']!=build_record['binary_sha256']:
        raise EvidenceError('run origin/build identity mismatch')
    if sha(log)!=record['log_sha256']:raise EvidenceError('run log hash mismatch')
    for path,digest in record['runner_hashes'].items():
        if sha(ROOT/path)!=digest:raise EvidenceError('run checker changed: '+path)
    expected='expected_failure' if is_negative(run) else 'pass'
    if record['result']!=expected:raise EvidenceError('wrong expected/positive run result')
    observed=validate_log(original,run,log.read_text(),record['status'],config['profile_instances'])
    if observed!=record['observations']:raise EvidenceError('observations no longer match native log')
    if bool(raw)!=bool(record['coverage']):raise EvidenceError('positive/negative native coverage mismatch')
    if coverage and record['coverage']:cov.load(record['coverage'],ROOT)
    return record

def report(data,original,runs,archive=False):
    builds={group:check_build(c) for group,c in {normalized_config(data,r['tier'])['build_group']:normalized_config(data,r['tier']) for r in runs}.items()}
    records=[];totals={p:{kind:Counter() for kind in ('ordinary','ignore','illegal')} for p in range(4)}
    index_cache={};first_audit=set();native=Counter()
    for run in runs:
        config=normalized_config(data,run['tier']);record=validate_one(data,original,run,config,builds[config['build_group']],coverage=False)
        if record['coverage']:
            coverage=record['coverage'];skeleton,values=cov.load(coverage,ROOT)
            key=coverage['skeleton_sha256']
            if key not in index_cache:index_cache[key]=cov.functional_index(skeleton,set(data['coverage_sources']),ROOT)
            bins=cov.functional_counts(index_cache[key],values)
            if key not in first_audit:
                with tempfile.NamedTemporaryFile(suffix='.dat',dir=BUILD) as temporary:
                    Path(temporary.name).write_bytes(cov.reconstruct(skeleton,values))
                    if bins!=oracle.functional_bins(Path(temporary.name),set(data['coverage_sources'])):raise EvidenceError('fast native decoder differs from unchanged original parser')
                first_audit.add(key)
            for kind in totals[run['profile']]:totals[run['profile']][kind].update(bins[kind])
            native['databases']+=1;native['counters']+=coverage['counter_count'];native['zero_counters']+=coverage['zero_counters'];native['raw_bytes']+=coverage['raw_bytes']
        records.append(record)
    functional={PROFILES[p]:{kind:{'defined':len(counts),'hit':sum(v>0 for v in counts.values()),'unhit':sorted(n for n,v in counts.items() if v==0),'counts':dict(sorted(counts.items()))} for kind,counts in kinds.items()} for p,kinds in totals.items()}
    result={'schema_version':1,'cpu':14,'status':'recorded_passing_campaign','verification_closure':'finite_campaign_only','recorded_at':now(),'manifest_sha256':sha(MANIFEST),'origin_manifest_sha256':sha(ORIGIN),'runs':records,'builds':builds,'summary':{'executions':len(records),'positive':sum(r['result']=='pass' for r in records),'negative':sum(r['result']=='expected_failure' for r in records),'canonical_origin_outcomes':len({r['origin_name'] for r in records if r['origin_name'] is not None}),'native_coverage':dict(native),'native_parser_audited_templates':sorted(first_audit)},'functional':functional}
    dump(BUILD/'report.json',result)
    print(json.dumps(result['summary'],indent=2),flush=True)
    if archive:archive_report(data,result)
    return result

def archive_report(data,result):
    out=BASE/'evidence'
    (out/'logs').mkdir(parents=True,exist_ok=True);(out/'receipts').mkdir(parents=True,exist_ok=True);(out/'builds').mkdir(parents=True,exist_ok=True)
    for record in result['runs']:
        name=record['name'];src=BUILD/'results'/(name+'.log')
        shutil.copyfile(src,out/'logs'/src.name)
        # Rebase transport paths only; retain native command and build identity.
        archived=json.loads(json.dumps(record))
        if archived['coverage']:
            for field in ('template','counters'):
                source=ROOT/archived['coverage'][field]
                destination=out/'coverage'/field/source.name
                destination.parent.mkdir(parents=True,exist_ok=True)
                if not destination.exists():shutil.copyfile(source,destination)
                archived['coverage'][field]=rel(destination)
        dump(out/'receipts'/(name+'.run.json'),archived)
    for group,receipt in result['builds'].items():dump(out/'builds'/(group+'.build.json'),receipt)
    archived_result=json.loads(json.dumps(result))
    archived_result['runs']=[read(out/'receipts'/(r['name']+'.run.json')) for r in result['runs']]
    dump(out/'summary.json',archived_result)
    print('ARCHIVED',rel(out/'summary.json'),flush=True)

def validate_archive(data=None,original=None):
    if data is None:data,original=manifest()
    out=BASE/'evidence';summary=read(out/'summary.json')
    if summary['manifest_sha256']!=sha(MANIFEST) or summary['origin_manifest_sha256']!=sha(ORIGIN):raise EvidenceError('archive contract manifest changed')
    runs=data['runs']+data['adapter_controls']
    if [r['name'] for r in summary['runs']]!=[r['name'] for r in runs]:raise EvidenceError('archive missing canonical or adapter outcomes')
    for group,receipt in summary['builds'].items():
        if read(out/'builds'/(group+'.build.json'))!=receipt or receipt['build_fingerprint']!=fingerprint(receipt['inputs']):raise EvidenceError('archived build fingerprint mismatch')
        for path,digest in receipt['inputs']['source_hashes'].items():
            if sha(ROOT/path)!=digest:raise EvidenceError('archived source changed: '+path)
    native=Counter();totals={p:{k:Counter() for k in ('ordinary','ignore','illegal')} for p in range(4)};indexes={}
    for run,stored in zip(runs,summary['runs']):
        config=normalized_config(data,run['tier']);receipt=summary['builds'][config['build_group']]
        if receipt['inputs']['configuration']!=config:raise EvidenceError('archived configuration mismatch')
        record=validate_one(data,original,run,config,receipt,coverage=False,archive_root=out)
        if stored!=record:raise EvidenceError('archived summary/run receipt mismatch')
        if record['coverage']:
            coverage=record['coverage'];skeleton,values=cov.load(coverage,ROOT);key=coverage['skeleton_sha256']
            if key not in indexes:indexes[key]=cov.functional_index(skeleton,set(data['coverage_sources']),ROOT)
            bins=cov.functional_counts(indexes[key],values)
            for kind in bins:totals[run['profile']][kind].update(bins[kind])
            native['databases']+=1;native['counters']+=coverage['counter_count'];native['zero_counters']+=coverage['zero_counters'];native['raw_bytes']+=coverage['raw_bytes']
    expected={'executions':len(runs),'positive':sum(not is_negative(r) for r in runs),'negative':sum(is_negative(r) for r in runs),'canonical_origin_outcomes':751,'native_coverage':dict(native),'native_parser_audited_templates':sorted(indexes)}
    if summary['summary']!=expected:raise EvidenceError('archived execution/native coverage totals differ')
    for p,kinds in totals.items():
        for kind,counts in kinds.items():
            expected_counts={'defined':len(counts),'hit':sum(v>0 for v in counts.values()),'unhit':sorted(n for n,v in counts.items() if v==0),'counts':dict(sorted(counts.items()))}
            if summary['functional'][PROFILES[p]][kind]!=expected_counts:raise EvidenceError('archived functional bins differ')
    print('PASS CPU14 inherited archive-only validation',json.dumps(expected),flush=True)
    return summary

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action',choices=['manifest','build','run','regress','report','archive','validate-archive'])
    parser.add_argument('--tier',action='append');parser.add_argument('--name',default='*');parser.add_argument('--profile',type=int)
    parser.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'))
    parser.add_argument('--uvm-home',default=str(ROOT/'.tools/uvm'));parser.add_argument('--jobs',type=int,default=int(os.environ.get('JOBS','1')))
    parser.add_argument('--resume',action='store_true');parser.add_argument('--keep-generated',action='store_true');parser.add_argument('--adapter-controls',action='store_true')
    args=parser.parse_args()
    if args.action=='manifest':print('MANIFEST',len(create_manifest()['runs']));return
    data,original=manifest()
    if args.action=='validate-archive':validate_archive(data,original);return
    runs=data['runs']+data['adapter_controls'] if args.adapter_controls or args.action in {'report','archive','regress'} else data['runs']
    runs=[r for r in runs if (not args.tier or r['tier'] in args.tier) and fnmatch.fnmatchcase(r['name'],args.name) and (args.profile is None or r['profile']==args.profile)]
    if not runs:raise EvidenceError('no declared outcomes selected')
    if args.action in {'report','archive'}:report(data,original,runs,archive=args.action=='archive');return
    built={}
    for run in runs:
        config=normalized_config(data,run['tier']);group=config['build_group']
        if group not in built:
            if args.action in {'build','regress'}:build(config,args)
            built[group]=check_build(config,args)
        if args.action!='build':run_one(data,original,run,config,built[group],args.resume)

if __name__=='__main__':
    try:main()
    except (EvidenceError,ValueError,OSError,KeyError) as error:
        print('CPU14 inherited evidence error:',error,file=sys.stderr);sys.exit(1)
