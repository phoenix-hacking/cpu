#!/usr/bin/env python3
"""Run exact actual-backend issue proofs and independently validate their archives."""
from __future__ import annotations
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path, PurePosixPath
import re
import signal
import subprocess
import sys
import tempfile
import time
import types
import zipfile

HERE=Path(__file__).resolve().parent
ROOT=HERE.parents[3]
BUILD=ROOT/'build/cpu14/formal-issue'
REPORT=HERE/'evidence.json'
sys.path.insert(0,str(HERE))
import lowering
import projection
component=lowering.component


def sha(path):return hashlib.sha256(path.read_bytes()).hexdigest()
def relative(path):return path.relative_to(ROOT).as_posix()
def write(path,data):
    path.parent.mkdir(parents=True,exist_ok=True)
    path.write_text(json.dumps(data,indent=2,sort_keys=True)+'\n')
def filemeta(path):return {'path':relative(path),'sha256':sha(path),'bytes':path.stat().st_size}
def env():return component.environment()
def manifest():return json.loads((HERE/'cases.json').read_text())

def inputs(case,tools):
    files=[ROOT/p for p in case['sources']]
    files += [HERE/p for p in ('cpu14_formal_issue.sv','cases.json','README.md','run.py','lowering.py','projection.py','preflight.py')]
    files += [HERE.parent/'formal'/p for p in ('run.py','requirements-linux-x86_64.txt','bootstrap.sh','counter_concat_regression.smt2')]
    return {'case':case,'tools':tools,'source_hashes':{relative(p):sha(p) for p in files},
            'flow':'actual-backend-selected-observers-exact-cursor-cone-full32-v1'}

def lowered_sources(case,out,create):
    paths=[];changes={}
    for name in case['sources']:
        original=ROOT/name;text=original.read_text()
        generated,audit=lowering.lower(text,original.name)
        if generated!=text:
            path=out/original.name
            if create:path.write_text(generated)
            if path.read_text()!=generated:raise ValueError('source lowering differs: '+name)
            paths.append(relative(path));changes[name]={**filemeta(path),'audit':audit}
        else:paths.append(name)
    return paths,changes

def commands(case,out,sources):
    parameters=' '.join('-G '+key+'='+str(value) for key,value in sorted(case['parameters'].items()))
    script=('read_slang --threads 1 --allow-use-before-declare --top cpu14_formal_issue '+parameters+' -D FORMAL '
        +' '.join(sources+[relative(HERE/'cpu14_formal_issue.sv')])
        +'; opt -full; memory_map; opt -full; wreduce; opt -full; async2sync; dffunmap; opt_clean; write_smt2 -wires '+relative(out/'model.smt2'))
    base=[str(ROOT/'.tools/formal/bin/yowasp-yosys-smtbmc'),'-s','z3','-S','memory_max_size=6144',
          '--logic','QF_BV','--unroll','--presat','--noprogress']
    full=base+['-t','0:4:32','--smtc',relative(out/'cursor-assumptions.smtc')]
    auxiliary=base+['-t','32']
    return {'elaborate':[str(ROOT/'.tools/formal/bin/yowasp-yosys'),'-Q','-q','-p',script],
      'cursor':auxiliary+['--smtc',relative(out/'cursor-assertions.smtc'),'--dump-vcd',relative(out/'cursor-failure.vcd'),relative(out/'cursor.smt2')],
      'cursor_negative':auxiliary+['--smtc',relative(out/'cursor-corrupt.smtc'),'--dump-vcd',relative(out/'cursor-corrupt.vcd'),relative(out/'cursor.smt2')],
      'safety':full+['--dump-vcd',relative(out/'failure.vcd'),relative(out/'model.smt2')],
      'cover':full+['-c','--dump-vcd',relative(out/'cover-%.vcd'),relative(out/'model.smt2')]}

def memory_usage(pid):
    rows={}
    for path in Path('/proc').glob('[0-9]*/stat'):
        try:
            text=path.read_text();parts=text[text.rfind(')')+2:].split()
            rows[int(path.parent.name)]=(int(parts[1]),int(parts[21])*os.sysconf('SC_PAGE_SIZE'))
        except (OSError,ValueError,IndexError):pass
    wanted={pid};changed=True
    while changed:
        changed=False
        for child,(parent,_) in rows.items():
            if parent in wanted and child not in wanted:wanted.add(child);changed=True
    return sum(rows[p][1] for p in wanted if p in rows)

def available_memory():
    values=dict(re.findall(r'^(\w+):\s+(\d+)',Path('/proc/meminfo').read_text(),re.M))
    return int(values['MemAvailable'])*1024

def run(command,log,timeout=900,expected=0,elaboration=False):
    limit=(2*1024**3 if elaboration else 6656*1024**2)
    if available_memory()<1024**3:raise ValueError('less than 1 GiB host memory available before formal command')
    start=time.monotonic();peak=0;reason=None
    with log.open('w') as output:
        process=subprocess.Popen(command,cwd=ROOT,env=env(),stdout=output,stderr=subprocess.STDOUT,start_new_session=True)
        while process.poll() is None:
            peak=max(peak,memory_usage(process.pid))
            if peak>limit:reason='process-tree memory guard'
            elif available_memory()<1024**3:reason='host available-memory guard'
            elif time.monotonic()-start>timeout:reason='time limit'
            if reason:
                os.killpg(process.pid,signal.SIGKILL);process.wait();break
            time.sleep(.2)
        code=process.wait()
    meta={'command':command,'exit_code':code,'log':relative(log),'log_sha256':sha(log),
          'elapsed_seconds':round(time.monotonic()-start,3),'peak_tree_bytes':peak,'tree_limit_bytes':limit}
    if reason or code!=expected:
        raise ValueError((reason or 'unexpected exit '+str(code))+'; '+relative(log)+'\n'+log.read_text()[-2500:])
    return meta

def checked_steps(text,action):
    intervals=re.findall(r'Checking '+action+r' in step(?:s)? (\d+)(?:(?: to |\.\.)(\d+))?\.\.',text)
    steps=[]
    for first,last in intervals:
        first=int(first);last=int(last) if last else first
        if last<first:raise ValueError('reversed solver interval')
        steps.extend(range(first,last+1))
    if len(steps)!=len(set(steps)):raise ValueError('overlapping solver intervals')
    return steps

def pass_log(text,bound=32):
    if text.count('Solver: z3')!=1 or text.count('Status: PASSED')!=1 or re.search(r'Status: (FAILED|PREUNSAT|UNKNOWN)|Unreached cover',text):
        raise ValueError('solver lacks exact positive status')
    for action in ('assumptions','assertions'):
        if checked_steps(text,action)!=list(range(bound)):raise ValueError('missing full-bound '+action+' checks')

def vcd_values(text):
    names={};scope=[];values={};snapshots={};step=None;in_values=False
    for line in text.splitlines():
        fields=line.split()
        if not fields:continue
        if fields[0]=='$scope':scope.append(fields[2])
        elif fields[0]=='$upscope':scope.pop()
        elif fields[0]=='$var':names[fields[3]]='.'.join(scope+[fields[4]])
        elif fields[0]=='$enddefinitions':in_values=True
        elif in_values and line[0] in 'b01xz':
            if line[0]=='b':bits,code=fields[0][1:],fields[1]
            else:bits,code=line[0],line[1:]
            name=names.get(code)
            if name is None:raise ValueError('unknown VCD identifier')
            if any(c not in '01' for c in bits):value=None
            else:value=int(bits,2)
            if name=='smt_step':
                if step is not None:snapshots[step]=values.copy()
                step=value
            values[name]=value
    if step is not None:snapshots[step]=values.copy()
    if not snapshots or list(snapshots)!=list(range(max(snapshots)+1)):raise ValueError('missing or noncontiguous VCD states')
    return snapshots

def wire(snapshot,name):
    full='cpu14_formal_issue.'+name
    if full not in snapshot or snapshot[full] is None:raise ValueError('missing concrete VCD wire '+name)
    return snapshot[full]

def model_inventory(case,out):
    model=(out/'model.smt2').read_text()
    if '(Array ' in model or '; yosys-smt2-assume ' in model:raise ValueError('unexpected model arrays or source assumptions')
    assertions=re.findall(r'^; yosys-smt2-assert (\S+) (\S+) (.+)$',model,re.M)
    covers=re.findall(r'^; yosys-smt2-cover (\S+) (\S+) (.+)$',model,re.M)
    labels={}
    for n,line in enumerate((HERE/'cpu14_formal_issue.sv').read_text().splitlines(),1):
        m=re.search(r'(formal_\w+):\s*assert\(',line)
        if m:labels[m.group(1)]=relative(HERE/'cpu14_formal_issue.sv')+':'+str(n)+'.'
    if case['parameters']['NEGATIVE']:labels.pop('formal_bounded_drain')
    lowered=(out/'cpu14_qualified_backend.sv').read_text().splitlines()
    premise=[n for n,line in enumerate(lowered,1) if 'assert(retire_number>=0&&retire_number<=WIDTH)' in line]
    if len(premise)!=1:raise ValueError('missing exact loop premise')
    labels['formal_retire_loop_bound']=relative(out/'cpu14_qualified_backend.sv')+':'+str(premise[0])+'.'
    if len(assertions)!=case['assertions'] or len(labels)!=case['assertions'] or len(covers)!=case['covers']:
        raise ValueError('protected property count differs: '+str((len(assertions),len(labels),len(covers))))
    selected={}
    for name,location in labels.items():
        matches=[{'id':a,'cell':b,'source':c} for a,b,c in assertions if c.startswith(location)]
        if len(matches)!=1:raise ValueError('protected assertion not selected exactly once: '+name)
        selected[name]=matches[0]
    if len({v['id'] for v in selected.values()})!=len(assertions):raise ValueError('extra or aliased protected assertion')
    return {'assertions':selected,'covers':[{'id':a,'cell':b,'source':c} for a,b,c in covers]}

def prepare_projection(out,create):
    projected,audit=projection.project((out/'model.smt2').read_text())
    contents={'cursor.smt2':projected,'cursor-assertions.smtc':projection.constraints('assert'),
              'cursor-corrupt.smtc':projection.constraints('assert',True),
              'cursor-assumptions.smtc':projection.constraints('assume')}
    result={}
    for name,text in contents.items():
        path=out/name
        if create:path.write_text(text)
        if path.read_text()!=text:raise ValueError('cursor projection or constraints differ: '+name)
        result[name]=filemeta(path)
    return {'artifacts':result,'ast':audit,'values':[projection.cursor_value(n) for n in range(32)],
            'negative_state':17,'credit':'auxiliary only; zero primary safety, cover or checker-negative credit'}

def check_command(meta,expected,code):
    command=meta['command']
    # Archived executions may move checkout directories. Only an absolute
    # executable checkout prefix is relocatable; all remaining argv are exact.
    executable=Path(expected[0]).relative_to(ROOT).as_posix()
    if not command[0].startswith('/') or not command[0].endswith('/'+executable) or command[1:]!=expected[1:]:
        raise ValueError('formal command changed')
    if expected[0].endswith('/yowasp-yosys'):
        directory=PurePosixPath(re.search(r'write_smt2 -wires (\S+)',expected[-1]).group(1)).parent
        log_name='elaborate.log';limit=2*1024**3
    elif expected[0].endswith('/z3'):
        directory=PurePosixPath(expected[-1]).parent;log_name=PurePosixPath(expected[-1]).stem+'.log';limit=6656*1024**2
    else:
        directory=PurePosixPath(expected[-1]).parent;limit=6656*1024**2
        if '--smtc' not in expected:log_name='check.log'
        else:
            constraint=PurePosixPath(expected[expected.index('--smtc')+1]).name
            log_name={'cursor-assertions.smtc':'cursor.log','cursor-corrupt.smtc':'cursor-negative.log',
                      'cursor-assumptions.smtc':'cover.log' if '-c' in expected else 'safety.log'}[constraint]
    if meta['log']!=str(directory/log_name):raise ValueError('formal log path differs from command')
    if meta['tree_limit_bytes']!=limit or not 0<=meta['peak_tree_bytes']<=limit or meta['elapsed_seconds']<0:
        raise ValueError('formal resource receipt differs')
    if meta['exit_code']!=code or sha(ROOT/meta['log'])!=meta['log_sha256']:
        raise ValueError('formal exit or log differs')
    if meta['peak_tree_bytes']>meta['tree_limit_bytes']:raise ValueError('recorded resource guard exceeded')
    return (ROOT/meta['log']).read_text()

def check_projection(record,out,invocation):
    expected=prepare_projection(out,False)
    if record['projection']!=expected:raise ValueError('same-case cursor projection receipt differs')
    passed=check_command(record['cursor'],invocation['cursor'],0);pass_log(passed)
    failed=check_command(record['cursor_negative'],invocation['cursor_negative'],1)
    if failed.count('Status: FAILED')!=1 or re.search(r'Status: (PASSED|PREUNSAT|UNKNOWN)',failed):
        raise ValueError('cursor corruption did not fail exactly')
    for action in ('assumptions','assertions'):
        if checked_steps(failed,action)!=list(range(18)):raise ValueError('cursor corruption failed at wrong state')
    failures=re.findall(r'Assert failed in (.+)',failed)
    # External SMTC assertions have a distinct diagnostic spelling.
    if not failures:failures=re.findall(r'Assert failed: (.+)',failed)
    if len(failures)!=1 or 'cursor-corrupt.smtc' not in failures[0]:raise ValueError('cursor corruption failed unintended assertion')
    witness=out/'cursor-corrupt.vcd'
    if record['cursor_witness']!=filemeta(witness):raise ValueError('cursor corruption witness differs')
    if re.findall(r'Writing trace to VCD file: (.+)',failed)!=[relative(witness)]:raise ValueError('cursor counterexample not solver-emitted')
    state=vcd_values(witness.read_text())[17]
    if wire(state,'cycle')!=17 or wire(state,'dut.delivery.priority_q')!=projection.cursor_value(17):
        raise ValueError('cursor counterexample lacks exact intended interior-state value')

def cover_witnesses(record,case,out,log,inventory):
    statements={x['source']:i for i,x in enumerate(inventory['covers'])}
    # Assign semantic cover conditions from their harness source lines, not
    # unstable Yosys cell order.
    source=(HERE/'cpu14_formal_issue.sv').read_text().splitlines()
    goals={}
    for row in inventory['covers']:
        line=int(re.search(r':(\d+)\.',row['source']).group(1));text=source[line-1]
        if 'allocated[0]' in text:kind='allocated'
        elif 'saw_hold' in text:kind='hold'
        elif 'saw_pair' in text:kind='pair'
        elif 'saw_reuse' in text:kind='reuse'
        elif 'saw_flush' in text:kind='cancel_or_retire'
        elif 'checks[24]' in text:kind='drain'
        else:raise ValueError('unknown semantic cover')
        goals[row['source']]=kind
    pending=[];reached=set();emitted=[]
    for line in log.splitlines():
        match=re.search(r'Reached cover statement in step (\d+) at (.+)',line)
        if match:
            step=int(match.group(1));location=match.group(2)
            matches=[s for s in goals if s in location]
            if len(matches)!=1 or matches[0] in reached or not 0<=step<32:raise ValueError('unexpected/duplicate/unbounded cover reach')
            pending.append((step,goals[matches[0]]));reached.add(matches[0])
        match=re.search(r'Writing trace to VCD file: (.+)',line)
        if match:
            name=match.group(1)
            if not pending:raise ValueError('unmatched cover witness')
            trace=vcd_values((ROOT/name).read_text());emitted.append(name)
            for step,kind in pending:
                state=trace[step]
                truth={'allocated':lambda:wire(state,'allocated')&3==3,
                  'hold':lambda:wire(state,'saw_hold')==1,'pair':lambda:wire(state,'saw_pair')==1,
                  'reuse':lambda:wire(state,'saw_reuse')==1,
                  'cancel_or_retire':lambda:(wire(state,'saw_flush')==1 and wire(state,'cancelled')!=0) if case['parameters']['FLUSH'] else wire(state,'retired')&3==3,
                  'drain':lambda:wire(state,'cycle')>=30 and (wire(state,'checks')>>24)&1==1}[kind]()
                if not truth:raise ValueError('cover witness does not satisfy actual goal '+kind)
            pending=[]
    if pending or len(reached)!=6:raise ValueError('not all covers have concrete solver witnesses')
    expected=[filemeta(ROOT/p) for p in sorted(set(emitted))]
    if record['witnesses']!=expected:raise ValueError('cover witness inventory differs')
    return len(reached)

def inspect(record,current):
    if record['inputs']!=current:raise ValueError('stale source/case/tool identity')
    case=current['case'];out=BUILD/case['name'];negative=bool(case['parameters']['NEGATIVE'])
    if record['status']!=('expected_failure' if negative else 'pass'):raise ValueError('unaccepted case status')
    sources,changes=lowered_sources(case,out,False)
    if record['lowered_rtl']!=changes:raise ValueError('source lowering audit differs')
    invocation=commands(case,out,sources)
    check_command(record['elaborate'],invocation['elaborate'],0)
    if record['model']!=filemeta(out/'model.smt2'):raise ValueError('emitted model differs')
    inventory=model_inventory(case,out)
    if record['properties']!=inventory:raise ValueError('protected property inventory differs')
    check_projection(record,out,invocation)
    safety=check_command(record['safety'],invocation['safety'],1 if negative else 0)
    if negative:
        if safety.count('Status: FAILED')!=1 or re.search(r'Status: (PASSED|PREUNSAT|UNKNOWN)',safety):raise ValueError('checker negative lacks exact failure')
        failed=re.findall(r'Assert failed in (.+)',safety)
        if len(failed)!=1 or inventory['assertions'][case['failure_label']]['source'] not in failed[0]:raise ValueError('checker negative failed an unintended assertion')
        checked=checked_steps(safety,'assertions')
        if not checked or checked!=list(range(checked[-1]+1)) or checked[-1]>=32 or checked_steps(safety,'assumptions')!=checked:
            raise ValueError('negative skipped solver checks')
        witness=out/'failure.vcd'
        if record['witness']!=filemeta(witness) or re.findall(r'Writing trace to VCD file: (.+)',safety)!=[relative(witness)]:
            raise ValueError('negative witness differs')
        states=vcd_values(witness.read_text())
        violations=[step for step,state in states.items() if wire(state,'cycle')>0 and ((wire(state,'checks')>>7)&1)==0]
        if not violations:raise ValueError('negative witness lacks actual unique-issue violation')
        for step in violations:
            checks=wire(states[step],'checks')&((1<<24)-1)
            if checks!=((1<<24)-1)^(1<<7):raise ValueError('negative witness violates another protected monitor')
    else:
        pass_log(safety)
        cover=check_command(record['cover'],invocation['cover'],0)
        if cover.count('Status: PASSED')!=1 or re.search(r'Status: (FAILED|PREUNSAT|UNKNOWN)|Unreached cover',cover):raise ValueError('cover command lacks exact pass')
        cover_witnesses(record,case,out,cover,inventory)


def execute(case,tools,timeout=900,elaborate_only=False):
    out=BUILD/case['name'];out.mkdir(parents=True,exist_ok=True)
    current=inputs(case,tools);stamp=out/'result.json'
    if stamp.exists() and not elaborate_only:
        record=json.loads(stamp.read_text())
        try:
            inspect(record,current);print('ISSUE_CURRENT',case['name'],flush=True);return record
        except (ValueError,KeyError,OSError):pass
    sources,changes=lowered_sources(case,out,True);invocation=commands(case,out,sources)
    record={'schema_version':1,'inputs':current,'status':'pending','lowered_rtl':changes}
    cached=None
    if (out/'elaboration.json').exists():
        candidate=json.loads((out/'elaboration.json').read_text())
        compiled=case['sources']+[relative(HERE/'cpu14_formal_issue.sv')]
        try:
            if candidate['inputs']['case']!=case or candidate['inputs']['tools']!=tools:
                raise ValueError('different elaboration case or tool')
            if any(candidate['inputs']['source_hashes'][name]!=current['source_hashes'][name] for name in compiled):
                raise ValueError('different compiled source')
            if candidate['lowered_rtl']!=changes or candidate['model']!=filemeta(out/'model.smt2'):
                raise ValueError('different elaborated source or model')
            check_command(candidate['elaborate'],invocation['elaborate'],0)
            cached=candidate['elaborate']
        except (ValueError,KeyError,OSError):pass
    if cached is None:
        print('ISSUE_ELABORATE',case['name'],flush=True)
        record['elaborate']=run(invocation['elaborate'],out/'elaborate.log',timeout,elaboration=True)
    else:
        print('ISSUE_ELABORATION_CURRENT',case['name'],flush=True);record['elaborate']=cached
    record['model']=filemeta(out/'model.smt2');record['properties']=model_inventory(case,out)
    record['projection']=prepare_projection(out,True)
    write(out/'elaboration.json',record)
    if elaborate_only:return record
    print('ISSUE_CURSOR',case['name'],flush=True)
    record['cursor']=run(invocation['cursor'],out/'cursor.log',timeout)
    record['cursor_negative']=run(invocation['cursor_negative'],out/'cursor-negative.log',timeout,1)
    record['cursor_witness']=filemeta(out/'cursor-corrupt.vcd');check_projection(record,out,invocation)
    negative=bool(case['parameters']['NEGATIVE'])
    print('ISSUE_NEGATIVE' if negative else 'ISSUE_SAFETY',case['name'],flush=True)
    record['safety']=run(invocation['safety'],out/'safety.log',timeout,1 if negative else 0)
    if negative:record['witness']=filemeta(out/'failure.vcd')
    else:
        print('ISSUE_COVER',case['name'],flush=True)
        record['cover']=run(invocation['cover'],out/'cover.log',timeout)
        emitted=re.findall(r'Writing trace to VCD file: (.+)',(out/'cover.log').read_text())
        record['witnesses']=[filemeta(ROOT/p) for p in sorted(set(emitted))]
    record['status']='expected_failure' if negative else 'pass'
    inspect(record,current);write(stamp,record)
    print('ISSUE_PASS',case['name'],flush=True)
    return record

def paths_for(records,preflights):
    paths=set()
    for record in records:
        out=BUILD/record['inputs']['case']['name'];paths.add(relative(out/'result.json'))
        paths.add(record['model']['path'])
        for item in record['lowered_rtl'].values():paths.add(item['path'])
        for item in record['projection']['artifacts'].values():paths.add(item['path'])
        for step in ('elaborate','cursor','cursor_negative','safety','cover'):
            if step in record:paths.add(record[step]['log'])
        paths.add(record['cursor_witness']['path'])
        for item in record.get('witnesses',[]):paths.add(item['path'])
        if 'witness' in record:paths.add(record['witness']['path'])
    for item in preflights['artifacts']:paths.add(item['path'])
    return paths

def archive(records,preflights,create):
    paths=paths_for(records,preflights)
    inventory={p:{'sha256':sha(ROOT/p),'bytes':(ROOT/p).stat().st_size} for p in sorted(paths)}
    path=HERE/'evidence-run.zip'
    if create:
        temporary=path.with_suffix('.zip.tmp')
        with zipfile.ZipFile(temporary,'w',zipfile.ZIP_DEFLATED,compresslevel=9) as output:
            for name in sorted(paths):
                info=zipfile.ZipInfo(name,date_time=(2000,1,1,0,0,0));info.compress_type=zipfile.ZIP_DEFLATED
                output.writestr(info,(ROOT/name).read_bytes())
        temporary.replace(path)
    return {**filemeta(path),'members':inventory,'member_count':len(paths)}

def certificate(records,tools,preflights,create):
    positive=[r for r in records if not r['inputs']['case']['parameters']['NEGATIVE']]
    negative=[r for r in records if r['inputs']['case']['parameters']['NEGATIVE']]
    return {'schema_version':1,'cpu':14,'kind':'actual_backend_accepted_issue_formal','status':'pass',
        'scope':manifest()['scope'],'source_hashes':{k:v for r in records for k,v in r['inputs']['source_hashes'].items()},
        'tool_identity':tools,'safety_cases':len(positive),'reached_covers':sum(r['inputs']['case']['covers'] for r in positive),
        'checker_negative_count':len(negative),'auxiliary_cursor_proofs':len(records),'auxiliary_cursor_controls':len(records),
        'preflights':preflights,'cases':[{**filemeta(BUILD/r['inputs']['case']['name']/'result.json'),'name':r['inputs']['case']['name'],
            'status':r['status'],'bound':32,'assertions':r['inputs']['case']['assertions'],'covers':0 if r in negative else 6} for r in records],
        'execution_archive':archive(records,preflights,create),
        'reproduce':'python3 cores/cpu14/verification/formal-issue/run.py',
        'limitations':['Finite 32-state bound and reduced two-slot/four-owner ALU scenarios only.',
          'Explicit fair service from cycle12; this is a bounded drainage claim under that premise.',
          'Original17 component proofs remain separately mandatory; auxiliary cursor and tool checks earn no primary credit.']}

def validate_current(report):
    import preflight
    tools=report['tool_identity'];records=[]
    for case in manifest()['cases']+manifest()['negatives']:
        record=json.loads((BUILD/case['name']/'result.json').read_text());inspect(record,inputs(case,tools));records.append(record)
    preflight.validate(report['preflights'],types.SimpleNamespace(**globals()))
    expected=certificate(records,tools,report['preflights'],False)
    if report!=expected:raise ValueError('issue certificate differs from independently derived receipts')
    return {'safety_cases':len(manifest()['cases']),'reached_covers':24,'checker_negative_count':1,
            'archive_sha256':report['execution_archive']['sha256']}

def validate_archive():
    report=json.loads(REPORT.read_text());meta=report['execution_archive'];archive_path=ROOT/meta['path']
    if filemeta(archive_path)!={k:meta[k] for k in ('path','sha256','bytes')}:raise ValueError('issue archive differs')
    with tempfile.TemporaryDirectory(prefix='cpu14-issue-archive-') as directory:
        relocated=Path(directory)
        for name,digest in report['source_hashes'].items():
            path=PurePosixPath(name)
            if path.is_absolute() or '..' in path.parts:raise ValueError('unsafe source path')
            data=(ROOT/name).read_bytes()
            if hashlib.sha256(data).hexdigest()!=digest:raise ValueError('current issue source differs: '+name)
            destination=relocated/name;destination.parent.mkdir(parents=True,exist_ok=True);destination.write_bytes(data)
        with zipfile.ZipFile(archive_path) as saved:
            names=saved.namelist()
            if len(names)!=len(set(names)) or set(names)!=set(meta['members']) or len(names)!=meta['member_count']:raise ValueError('issue archive member inventory differs')
            for name in names:
                path=PurePosixPath(name)
                if path.is_absolute() or '..' in path.parts or not name.startswith('build/cpu14/formal-issue/'):raise ValueError('unsafe archived execution path')
                data=saved.read(name)
                if meta['members'][name]!={'sha256':hashlib.sha256(data).hexdigest(),'bytes':len(data)}:raise ValueError('archived issue member differs')
                destination=relocated/name;destination.parent.mkdir(parents=True,exist_ok=True);destination.write_bytes(data)
        destination=relocated/meta['path'];destination.write_bytes(archive_path.read_bytes())
        previous_root,previous_build,previous_here=globals()['ROOT'],globals()['BUILD'],globals()['HERE']
        globals()['ROOT']=relocated;globals()['BUILD']=relocated/'build/cpu14/formal-issue';globals()['HERE']=relocated/previous_here.relative_to(previous_root)
        try:return validate_current(report)
        finally:globals()['ROOT']=previous_root;globals()['BUILD']=previous_build;globals()['HERE']=previous_here

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--case',action='append');parser.add_argument('--timeout',type=int,default=900)
    parser.add_argument('--elaborate-only',action='store_true');parser.add_argument('--validate',action='store_true')
    args=parser.parse_args()
    try:
        if args.validate:
            print('CPU14_ISSUE_FORMAL_ARCHIVE_PASS',json.dumps(validate_archive(),sort_keys=True));return 0
        import preflight
        tools=component.tool_identity(env());checked=preflight.execute(tools)
        defined=manifest();cases=defined['cases']+defined['negatives']
        if args.case:
            if not set(args.case)<={c['name'] for c in cases}:raise ValueError('unknown issue case')
            cases=[c for c in cases if c['name'] in args.case]
        records=[execute(case,tools,args.timeout,args.elaborate_only) for case in cases]
        if args.elaborate_only or args.case:
            print('CPU14_ISSUE_PARTIAL no full certificate written');return 0
        evidence=certificate(records,tools,checked,True);write(REPORT,evidence)
        validate_archive()
        print('CPU14_ISSUE_FORMAL_PASS safety=4 covers=24 negatives=1 auxiliary=5+5')
        return 0
    except (ValueError,OSError,KeyError,subprocess.SubprocessError) as error:
        print('FAIL CPU14 issue formal:',error,file=sys.stderr);return 1

if __name__=='__main__':raise SystemExit(main())
