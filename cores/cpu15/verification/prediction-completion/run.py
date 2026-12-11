#!/usr/bin/env python3
"""Source-bound actual-core consumer/timing supplement; no stage graduation claim."""
from __future__ import annotations
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import zipfile

BASE = Path(__file__).resolve().parent
ROOT = BASE.parents[3]
BUILD = ROOT / 'build/cpu15-prediction-completion'
MANIFEST = BASE / 'sources.json'
EVIDENCE = BASE / 'evidence.json'
ARCHIVE = BASE / 'evidence-run.zip'
TOP = 'cpu15_prediction_completion_tb'
SCOPE = 'integrated_prediction_consumer_timing'
MUTATION_SOURCE = 'cores/cpu15/rtl/runahead_integrated/cpu15_runahead_operand_fabric.sv'
MUTATION_OLD = 'eligible[e][s]=1;speculative[e][s]=1;candidate_value[e][s]=value_offer_i.value;'
MUTATION_NEW = "eligible[e][s]=1;speculative[e][s]=1;candidate_value[e][s]=value_offer_i.value+64'd1;"
FATAL = 'CPU15_PC_ROUTE_VALUE'


def require(value, why):
    if not value:
        raise ValueError(why)


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def relative(path):
    return str(Path(path).relative_to(ROOT))


def read(path):
    return json.loads(Path(path).read_text())


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=2, sort_keys=True) + '\n')


def sources():
    m = read(MANIFEST)
    require(m['cpu'] == 15 and m['scope'] == SCOPE and m['top'] == TOP and m['width'] == 6 and m['seeds'] == [1,42], 'Changed finite configuration')
    require(len(m['sources']) == len(set(m['sources'])) and all((ROOT / p).is_file() for p in m['sources']), 'Invalid source inventory')
    return m


def identities():
    return {p: sha(ROOT / p) for p in sorted(set(sources()['sources']) | {
        relative(MANIFEST), relative(Path(__file__)), relative(BASE / 'README.md'),
        relative(BASE / 'test_validator.py')})}


def execute(cmd, path, timeout=3600):
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open('w') as stream:
        result = subprocess.run(cmd, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT, timeout=timeout)
    return {'command': cmd, 'returncode': result.returncode, 'log': relative(path), 'sha256': sha(path)}


def commands(variant, workspace):
    require(variant in ('healthy', 'route-corruption'), 'Unknown build variant')
    compiled = list(sources()['sources'])
    if variant == 'route-corruption':
        compiled[compiled.index(MUTATION_SOURCE)] = 'build/cpu15-prediction-completion/variants/route-corruption/cpu15_runahead_operand_fabric.sv'
    directory = Path(workspace) / 'build/cpu15-prediction-completion/obj' / variant
    tool = Path(workspace) / '.tools/python/verilator/bin/verilator'
    generate = [str(tool), '--cc', '--exe', '--main', '--timing', '--assert', '--coverage-user',
                '--output-split-cfuncs', '500', '--unroll-count', '4', '--output-groups', '16', '--output-groups-size', '8388608',
                '-Wall', '-Wno-UNUSEDSIGNAL', '-Wno-UNUSEDPARAM', '-Wno-PINCONNECTEMPTY',
                *compiled, '--top-module', TOP, '--Mdir', str(directory), '-o', 'cpu15_prediction_completion']
    link = ['make', '-C', str(directory), '-f', 'V' + TOP + '.mk', '-j', '1', 'CXX=/usr/bin/g++', 'LINK=/usr/bin/g++',
            'OPT_FAST=-O0', 'OPT_SLOW=-O0', 'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384']
    return compiled, generate, link


def execution_command(binary, seed, negative, workspace):
    command = [str(Path(workspace) / binary), f'+SEED={seed}']
    if not negative:
        command.extend([f'+verilator+seed+{seed}',
                        f'+verilator+coverage+file+{workspace}/build/cpu15-prediction-completion/coverage-{seed}.dat'])
    return command


def build(variant):
    compiled, cmd, link = commands(variant, ROOT)
    if variant == 'route-corruption':
        original = (ROOT / MUTATION_SOURCE).read_text()
        require(original.count(MUTATION_OLD) == 1, 'Mutation must target one actual production expression')
        p = BUILD / 'variants/route-corruption/cpu15_runahead_operand_fabric.sv'
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(original.replace(MUTATION_OLD, MUTATION_NEW))
    directory = BUILD / 'obj' / variant
    # A normal incremental build may reuse unchanged generated objects. Verilator
    # regenerates the real mutation and Make rebuilds every changed dependency.
    if variant != 'healthy' and not directory.exists() and (BUILD / 'obj/healthy').is_dir():
        shutil.copytree(BUILD / 'obj/healthy', directory)
    directory.mkdir(parents=True, exist_ok=True)
    binary = directory / 'cpu15_prediction_completion'
    tool = ROOT / '.tools/python/verilator/bin/verilator'
    identity = {'sources': {p:sha(ROOT/p) for p in compiled}, 'generate_command': cmd, 'link_command': link,
                'verilator_sha256':sha(tool), 'verilator_bin_sha256':sha(tool.with_name('verilator_bin')),
                'compiler_sha256':sha('/usr/bin/g++')}
    receipt = BUILD / (variant + '-build.json')
    if receipt.is_file() and binary.is_file():
        old = read(receipt)
        if old['identity'] == identity and old['binary_sha256'] == sha(binary):
            require(all(sha(ROOT / old[k]['log']) == old[k]['sha256'] and old[k]['returncode'] == 0 for k in ('generate','link')), 'Cached logs changed')
            return old
    print('CPU15_PC_BUILD ' + variant, flush=True)
    generation = execute(cmd, BUILD / 'logs' / (variant + '-generate.log'))
    require(generation['returncode'] == 0, 'Native generation failed: ' + generation['log'])
    linked = execute(link, BUILD / 'logs' / (variant + '-link.log'))
    require(linked['returncode'] == 0 and binary.is_file(), 'Native build failed: ' + linked['log'])
    require(identity['sources'] == {p:sha(ROOT/p) for p in compiled}, 'Compiled source changed during build')
    result = {'variant':variant, 'identity':identity, 'generate':generation, 'link':linked,
              'binary':relative(binary), 'binary_sha256':sha(binary)}
    write(receipt, result)
    return result


def fields(line):
    parts = line.split()[1:]
    require(all(re.fullmatch('[a-z_]+=[0-9]+', p) for p in parts), 'Malformed integer metric')
    result={k:int(v) for k,v in (p.split('=') for p in parts)}
    require(len(parts)==len(result), 'Duplicate metric')
    return result


def inspect(text, seed, negative=False):
    starts = [x for x in text.splitlines() if x.startswith('CPU15_PC_BEGIN ')]
    require(len(starts) == 1 and fields(starts[0]) == {'seed':seed,'width':6}, 'Wrong execution identity')
    require(not re.search('Segmentation fault|%Warning|TIMEOUT|WATCHDOG', text), 'Unexpected runtime failure')
    finishes = [x for x in text.splitlines() if x.startswith('CPU15_PC_PASS ')]
    if negative:
        failures=re.findall(r'(?:%Fatal|%Error):.*?Assertion failed.*?: (CPU15_[A-Z_]+)',text)
        require(not finishes and failures == [FATAL], 'Expected exact independent route checker failure')
        return {'fatal':FATAL}
    require(len(finishes)==1 and '%Error' not in text, 'Missing unique accepted completion')
    metrics=fields(finishes[0])
    rows=[fields(x) for x in text.splitlines() if x.startswith('CPU15_PC_CASE ')]
    expected=[(k,c,0,0) for k in range(4) for c in range(2)] + [(k,c,t,1) for k in range(4) for c in range(2) for t in range(2)]
    require(len(rows)==24 and metrics['cases']==24 and metrics['cells']==16, 'Incomplete required case inventory')
    for number,(row,setting) in enumerate(zip(rows,expected)):
        require((row['kind'],row['changed'],row['before'],row['enabled'])==setting and row['case']==number, 'Wrong scenario ordering or identity')
        require(row['checks']>1000 and row['cycles']>0 and row['records']>=27, 'Vacuous architectural execution')
        if row['enabled']:
            require(row['routes']>=1 and 0<row['route_cycle']<row['validation_cycle'], 'Missing actual predicted route')
            require(row['replays']==row['changed'], 'Wrong independent recovery count')
            if row['before'] and row['changed']:
                require(row['captures']==0 and row['consumers']==0 and row['canceled']==1 and row['replay_cycle']>row['validation_cycle'], 'Inflight mismatch not canceled')
            elif row['before']:
                require(0<row['validation_cycle']<row['capture_cycle']<row['consumer_cycle'] and row['captures']>=1, 'Missing validation-before-consumer witness')
            else:
                require(0<row['route_cycle']<row['capture_cycle']<row['consumer_cycle']<row['validation_cycle'], 'Missing consumer-before-validation witness')
    for key in ('checks','cycles','records'):
        require(sum(r[key] for r in rows)==metrics[key], 'Case and aggregate totals differ')
    require(metrics['predictions']==16 and metrics['writes']==metrics['coherent_stores']==120, 'Wrong mechanism/store totals')
    return {'metrics':metrics,'cases':rows}


def totals(outcomes):
    positive = [row['result']['metrics'] for row in outcomes if not row['negative']]
    return {'positive': len(positive), 'negative': sum(row['negative'] for row in outcomes),
            'architectural_cases': sum(row['cases'] for row in positive),
            'distinct_consumer_timing_cells': 16, 'consumer_timing_executions': sum(row['cells'] for row in positive),
            'architectural_records': sum(row['records'] for row in positive),
            'trace_comparisons': sum(row['comparisons'] for row in positive),
            'predictions': sum(row['predictions'] for row in positive),
            'coherent_stores': sum(row['coherent_stores'] for row in positive)}


def run():
    initial=identities()
    healthy=build('healthy')
    outcomes=[]
    for seed in sources()['seeds']:
        log=BUILD/'logs'/f'healthy-seed-{seed}.log'
        command=execution_command(healthy['binary'],seed,False,ROOT)
        require(sha(ROOT/healthy['binary'])==healthy['binary_sha256'], 'Positive binary changed before execution')
        record=execute(command,log,300)
        require(sha(ROOT/healthy['binary'])==healthy['binary_sha256'], 'Positive binary changed during execution')
        require(record['returncode']==0,'Positive simulation failed: '+str(log))
        outcomes.append({'seed':seed,'negative':False,'execution':record,'result':inspect(log.read_text(),seed)})
    mutated=build('route-corruption')
    log=BUILD/'logs/route-corruption.log'
    require(sha(ROOT/mutated['binary'])==mutated['binary_sha256'], 'Mutated binary changed before execution')
    record=execute(execution_command(mutated['binary'],1,True,ROOT),log,300)
    require(sha(ROOT/mutated['binary'])==mutated['binary_sha256'], 'Mutated binary changed during execution')
    require(record['returncode']!=0,'Real RTL mutation survived')
    outcomes.append({'seed':1,'negative':True,'execution':record,'result':inspect(log.read_text(),1,True)})
    require(initial==identities(),'Qualified inputs changed during execution')
    members={}
    files=[BUILD/'healthy-build.json',BUILD/'route-corruption-build.json']
    for receipt in (healthy,mutated):
        files.extend([ROOT/receipt['generate']['log'],ROOT/receipt['link']['log'],ROOT/receipt['binary']])
    files.extend(ROOT/r['execution']['log'] for r in outcomes)
    files.extend(BUILD/f'coverage-{s}.dat' for s in sources()['seeds'])
    files.append(BUILD/'variants/route-corruption/cpu15_runahead_operand_fabric.sv')
    with zipfile.ZipFile(ARCHIVE,'w',zipfile.ZIP_DEFLATED) as z:
        for p in sorted(set(files)):
            require(p.is_file(),'Missing execution companion: '+str(p))
            name=relative(p);z.write(p,name);members[name]={'sha256':sha(p),'bytes':p.stat().st_size}
    record={'schema_version':1,'cpu':15,'scope':sources()['scope'],'status':'pass','stage_graduation':'open',
            'source_hashes':initial,'builds':[healthy,mutated],'outcomes':outcomes,'totals':totals(outcomes),
            'archive':{'path':relative(ARCHIVE),'sha256':sha(ARCHIVE),'bytes':ARCHIVE.stat().st_size,'members':members}}
    write(EVIDENCE,record)
    validate()


def validate_record(r, files):
    require(r['schema_version']==1 and r['cpu']==15 and r['scope']==SCOPE and
            r['status']=='pass' and r['stage_graduation']=='open' and r['source_hashes']==identities(), 'Source or scoped status mismatch')
    require(r['totals']==totals(r['outcomes']), 'Summary totals differ from checked executions')
    require(set(files)==set(r['archive']['members']), 'Archive membership changed')
    for name,info in r['archive']['members'].items():
        data=files[name];require(len(data)==info['bytes'] and hashlib.sha256(data).hexdigest()==info['sha256'],'Archive member changed')
    require([b['variant'] for b in r['builds']]==['healthy','route-corruption'], 'Build inventory changed')
    generator=r['builds'][0]['identity']['generate_command'][0]
    suffix='/.tools/python/verilator/bin/verilator'
    require(isinstance(generator,str) and generator.endswith(suffix), 'Wrong generation executable')
    workspace=generator[:-len(suffix)]
    require(workspace and Path(workspace).is_absolute() and Path(workspace).as_posix()==workspace and
            '..' not in Path(workspace).parts, 'Noncanonical recorded workspace')
    mutation_path='build/cpu15-prediction-completion/variants/route-corruption/cpu15_runahead_operand_fabric.sv'
    original=(ROOT/MUTATION_SOURCE).read_text()
    require(original.count(MUTATION_OLD)==1 and files[mutation_path]==original.replace(MUTATION_OLD,MUTATION_NEW).encode(), 'Archived mutation is not the exact production edit')
    for b in r['builds']:
        compiled,generate,link=commands(b['variant'],workspace)
        expected={p:hashlib.sha256(files[p]).hexdigest() if p==mutation_path else sha(ROOT/p) for p in compiled}
        require(b['identity']['sources']==expected, 'Compiled source identities differ from current production or exact mutation')
        require(json.loads(files['build/cpu15-prediction-completion/'+b['variant']+'-build.json'])==b, 'Archived build receipt disagrees with certificate')
        require(b['identity']['generate_command']==generate and b['identity']['link_command']==link,
                'Build commands differ from the qualified assertions, source order, flags or output paths')
        require(b['generate']['command']==generate and b['link']['command']==link, 'Executed build commands disagree with qualified recipe')
        expected_binary='build/cpu15-prediction-completion/obj/'+b['variant']+'/cpu15_prediction_completion'
        require(b['binary']==expected_binary, 'Build binary path is not bound to its variant')
        require(files[b['binary']][:4]==b'\x7fELF' and hashlib.sha256(files[b['binary']]).hexdigest()==b['binary_sha256'],'Binary identity changed')
        for kind in ('generate','link'):
            require(b[kind]['returncode']==0 and hashlib.sha256(files[b[kind]['log']]).hexdigest()==b[kind]['sha256'],'Build receipt changed')
    require([(x['seed'],x['negative']) for x in r['outcomes']]==[(1,False),(42,False),(1,True)],'Execution inventory changed')
    for outcome in r['outcomes']:
        variant='route-corruption' if outcome['negative'] else 'healthy'
        expected_binary='build/cpu15-prediction-completion/obj/'+variant+'/cpu15_prediction_completion'
        execution=outcome['execution']
        require(execution['command']==execution_command(expected_binary,outcome['seed'],outcome['negative'],workspace),
                'Execution command differs from the qualified binary, seed or coverage arguments')
        require((execution['returncode']!=0)==outcome['negative'], 'Execution status contradicts the result class')
        log=files[execution['log']]
        require(hashlib.sha256(log).hexdigest()==execution['sha256'],'Execution log identity changed')
        require(inspect(log.decode(),outcome['seed'],outcome['negative'])==outcome['result'],'Independent result validation changed')


def validate():
    r=read(EVIDENCE)
    require(r['archive']['path']==relative(ARCHIVE) and r['archive']['sha256']==sha(ARCHIVE) and
            r['archive']['bytes']==ARCHIVE.stat().st_size,'Archive changed')
    with zipfile.ZipFile(ARCHIVE) as z:
        require(len(z.namelist())==len(set(z.namelist())) and set(z.namelist())==set(r['archive']['members']),'Archive membership changed')
        validate_record(r,{name:z.read(name) for name in z.namelist()})
    print('CPU15_PC_VALIDATED positives=2 negatives=1 architectural_cases=48 enabled_cells=32 stage=open',flush=True)


if __name__=='__main__':
    parser=argparse.ArgumentParser();parser.add_argument('action',choices=['run','validate','build']);args=parser.parse_args()
    try:
        if args.action=='run':run()
        elif args.action=='validate':validate()
        else:build('healthy')
    except (ValueError,subprocess.TimeoutExpired) as e:
        print('CPU15_PC_REJECTED '+str(e),file=sys.stderr);sys.exit(1)
