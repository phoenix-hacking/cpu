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
import invariant
import encoding
component=lowering.component


def sha(path):return hashlib.sha256(path.read_bytes()).hexdigest()
def relative(path):return path.relative_to(ROOT).as_posix()
def write(path,data):
    path.parent.mkdir(parents=True,exist_ok=True)
    path.write_text(json.dumps(data,indent=2,sort_keys=True)+'\n')
def filemeta(path):return {'path':relative(path),'sha256':sha(path),'bytes':path.stat().st_size}
def env():return component.environment()
def manifest():
    document=json.loads((HERE/'cases.json').read_text())
    expected={('issue-'+mode+('-flush-reuse' if flush else '-reuse')):{'MODE':value,'FLUSH':flush,'NEGATIVE':0}
              for mode,value in (('central',0),('clustered',2)) for flush in (0,1)}
    expected['negative-duplicate-issue']={'MODE':0,'FLUSH':0,'NEGATIVE':1}
    cases=document['cases']+document['negatives']
    if len(document['cases'])!=4 or len(document['negatives'])!=1 or len({c['name'] for c in cases})!=5:
        raise ValueError('issue manifest case inventory changed')
    for case in cases:
        if case['name'] not in expected or case['parameters']!=expected[case['name']] or case['bound']!=32 or case['covers']!=6:
            raise ValueError('issue case scope or bound changed')
        negative=bool(case['parameters']['NEGATIVE'])
        if case['assertions']!=(25 if negative else 26) or case['top']!='cpu14_formal_issue':
            raise ValueError('issue protected property inventory changed')
        if negative and case.get('failure_label')!='formal_issue_unique':raise ValueError('negative marker changed')
        if case['sources']!=document['cases'][0]['sources'] or case['sources'][-1]!='cores/cpu14/rtl/cpu14_qualified_backend.sv':
            raise ValueError('issue actual-RTL source inventory changed')
    if any(c['parameters']['NEGATIVE'] for c in document['cases']) or not document['negatives'][0]['parameters']['NEGATIVE']:
        raise ValueError('primary and control case roles changed')
    return document

def inputs(case,tools):
    files=[ROOT/p for p in case['sources']]
    files += [HERE/p for p in ('cpu14_formal_issue.sv','cases.json','README.md','run.py','lowering.py','projection.py','preflight.py','invariant.py','encoding.py','bridge.py')]
    files += [HERE.parent/'formal'/p for p in ('run.py','requirements-linux-x86_64.txt','bootstrap.sh','counter_concat_regression.smt2')]
    return {'case':case,'tools':tools,'source_hashes':{relative(p):sha(p) for p in files},
            'flow':'actual-backend-selected-observers-proved-full-width-encoding-original-trace-lift-full32-v2'}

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
    full_base=['python3',relative(HERE/'bridge.py'),'--plan',relative(out/'encoding-plan.json')]+base[1:]
    constraints=['--smtc',relative(out/'cursor-assumptions.smtc'),'--smtc',relative(out/'invariant-assumptions.smtc')]
    full=full_base+['-t','0:4:32']+constraints
    auxiliary=base+['-t','32']
    return {'elaborate':[str(ROOT/'.tools/formal/bin/yowasp-yosys'),'-Q','-q','-p',script],
      'cursor':auxiliary+['--smtc',relative(out/'cursor-assertions.smtc'),'--dump-vcd',relative(out/'cursor-failure.vcd'),relative(out/'cursor.smt2')],
      'cursor_negative':auxiliary+['--smtc',relative(out/'cursor-corrupt.smtc'),'--dump-vcd',relative(out/'cursor-corrupt.vcd'),relative(out/'cursor.smt2')],
      'invariant':[str(ROOT/'.tools/formal/bin/z3'),'memory_max_size=1536','-smt2',relative(out/'invariant-unrolled.smt2')],
      'encoding':[str(ROOT/'.tools/formal/bin/z3'),'memory_max_size=1536','-smt2',relative(out/'encoding-proof.smt2')],
      'safety':full+['--dump-vcd',relative(out/'failure.vcd'),relative(out/'model.smt2')],
      'cover':full_base+['-t','32']+constraints+['-c','--dump-vcd',relative(out/'cover-%.vcd'),relative(out/'model.smt2')]}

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
    assertions=re.findall(r'^; yosys-smt2-assert (\S+) (\S+)(?: ([^\n]+))?$',model,re.M)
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
        matches=[{'id':a,'cell':b,'source':c or location} for a,b,c in assertions if (b==name if name!='formal_retire_loop_bound' else c.startswith(location))]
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
    return {'artifacts':result,'ast':audit,'values':[projection.cursor_value(n) for n in range(32)],'cycle_values':list(range(32)),
            'negative_state':17,'credit':'auxiliary only; zero primary safety, cover or checker-negative credit'}

def prepare_invariant(out,create):
    model=(out/'model.smt2').read_text();audit=invariant.derive(model)
    source=invariant.query(model,audit);expanded,unrolling=invariant.unroll_query(source)
    contents={'invariant-candidates.json':json.dumps(audit,indent=2,sort_keys=True)+'\n',
              'invariant.smt2':source,'invariant-unrolled.smt2':expanded,
              'invariant-unrolling.json':json.dumps(unrolling,indent=2,sort_keys=True)+'\n',
              'invariant-assumptions.smtc':invariant.assumptions(audit)}
    artifacts={}
    for name,text in contents.items():
        path=out/name
        if create:path.write_text(text)
        if path.read_text()!=text:raise ValueError('inductive fact/query/unrolling differs: '+name)
        artifacts[name]=filemeta(path)
    return {'artifacts':artifacts,'fact_count':len(audit['facts']),'known_bits':audit['known_bits'],
            'production_registers':audit['production_registers'],'derivation_iterations':audit['iterations'],
            'base_queries':1,'step_queries':2,'nonvacuity_queries':3,'controlled_negatives':1,
            'condition':'cycle != 0; synchronous-reset state at cycle0 is unrestricted',
            'credit':'auxiliary induction only; no primary safety/cover/checker-negative credit'}

def check_invariant(record,out,invocation):
    expected=prepare_invariant(out,False)
    if record['invariant']!=expected:raise ValueError('inductive-fact receipt differs')
    text=check_command(record['invariant_proof'],invocation['invariant'],0)
    audit=json.loads((out/'invariant-candidates.json').read_text())
    unrolling=json.loads((out/'invariant-unrolling.json').read_text())
    witness=invariant.inspect_unrolled_log(text,audit,unrolling)
    if record['invariant_witness']!=witness:raise ValueError('inductive-fact controlled witness differs')

def prepare_encoding(out,create):
    candidates=json.loads((out/'invariant-candidates.json').read_text())
    plan=encoding.make_plan((out/'model.smt2').read_text(),candidates)
    contents={'encoding-plan.json':json.dumps(plan,indent=2,sort_keys=True)+'\n',
              'encoding-proof.smt2':encoding.query(plan)}
    for name,path in (('smtbmc.py',ROOT/'.tools/formal/yowasp_yosys/smtbmc.py'),
                      ('smtio.py',ROOT/'.tools/formal/yowasp_yosys/share/python3/smtio.py')):
        target=out/('encoding-'+name)
        if create:target.write_bytes(path.read_bytes())
        if sha(target)!=encoding.PINNED[name]:raise ValueError('encoding tool source differs')
        contents['encoding-'+name]=target.read_text()
    artifacts={}
    for name,text in contents.items():
        path=out/name
        if create:path.write_text(text)
        if path.read_text()!=text:raise ValueError('encoding plan or exact proof query differs')
        artifacts[name]=filemeta(path)
    return {'artifacts':artifacts,'fact_count':len(plan['facts']),'equivalence_queries':3,
            'nonvacuity_queries':1,'controlled_negatives':1,'state0_unmodified':True,
            'active_states':list(range(1,32)),'credit':'auxiliary state-encoding equivalence only; zero primary credit'}

def check_encoding_lemma(record,out,invocation):
    if record['encoding']!=prepare_encoding(out,False):raise ValueError('encoding equivalence receipt differs')
    text=check_command(record['encoding_proof'],invocation['encoding'],0)
    witness=encoding.inspect_log(text,json.loads((out/'encoding-plan.json').read_text()))
    if record['encoding_witness']!=witness:raise ValueError('encoding bad-mask witness differs')

def encoding_artifacts(out,kind):
    return {suffix:filemeta(out/(kind+'-'+suffix)) for suffix in
            ('encoding.json','expansions.jsonl.gz','solver-input.smt2.gz')}

def check_encoding_execution(record,out,kind,code):
    if record[kind+'_encoding']!=encoding_artifacts(out,kind):raise ValueError('encoding runtime artifacts differ')
    plan=json.loads((out/'encoding-plan.json').read_text());meta=json.loads((out/(kind+'-encoding.json')).read_text())
    _,instrumentation=encoding.instrument((out/'encoding-smtbmc.py').read_text())
    if meta['schema_version']!=1 or meta['exit_code']!=code or meta['plan_sha256']!=sha(out/'encoding-plan.json') or meta['model_sha256']!=sha(out/'model.smt2') or meta['wrapper_sha256']!=sha(HERE/'bridge.py'):
        raise ValueError('encoding runtime/source identity differs')
    if meta['tool_sources']!=encoding.PINNED or meta['instrumentation']!=instrumentation or meta['unmatched_expansions']!=0:
        raise ValueError('encoding pinned control flow or expansion completeness differs')
    if kind=='safety' and meta['cover_helpers']:raise ValueError('cover helper introduced into safety query')
    states=meta['states']
    if not states or states!=['s'+str(n) for n in range(len(states))] or len(states)>32 or (kind=='safety' and code==0 and len(states)!=32):
        raise ValueError('encoding execution changed the state bound')
    if meta['encoding_by_state']!={state:len(plan['facts']) for state in states[1:]}:raise ValueError('encoding skipped or extended active accessor inventory')
    encoding.validate_expansions(plan,(out/'model.smt2').read_text(),out/(kind+'-expansions.jsonl.gz'),out/(kind+'-solver-input.smt2.gz'),meta)
    log=(out/(kind+'.log')).read_text();captures=re.findall(r'^CPU14_ORIGINAL_STATE_CAPTURE (.+)$',log,re.M)
    if captures!=meta['captures'] or len(captures)!=len(set(captures)):raise ValueError('state capture inventory differs from solver execution')
    return captures

def lift_targets(case,out,inventory,log):
    negative=bool(case['parameters']['NEGATIVE']);pending=[];targets={}
    if negative:
        path=out/'failure.states.json';capture=json.loads(path.read_text())
        symbol='|'+projection.TOP+'_a '+inventory['assertions'][case['failure_label']]['id']+'|'
        selected=[{'step':state['step'],'symbol':symbol,'value':False} for state in capture['states'] if state['properties'][symbol]=='false']
        if not selected:raise ValueError('negative capture lacks exact original unique-issue failure')
        return {relative(path):selected}
    for line in log.splitlines():
        match=re.search(r'Reached cover statement in step (\d+) at (.+)',line)
        if match:
            rows=[r for r in inventory['covers'] if r['source'] in match[2]]
            if len(rows)!=1:raise ValueError('ambiguous original cover target')
            pending.append({'step':int(match[1]),'symbol':'|'+projection.TOP+'_c '+rows[0]['id']+'|','value':True})
        match=re.search(r'Writing trace to VCD file: (.+)',line)
        if match:
            path=PurePosixPath(match[1]).with_suffix('.states.json').as_posix()
            if not pending or path in targets:raise ValueError('original cover targets lack unique trace')
            targets[path]=pending;pending=[]
    if pending or sum(len(v) for v in targets.values())!=6:raise ValueError('original lift does not cover all six exact goals')
    return targets

def prepare_lifts(case,out,inventory,create,timeout=900):
    kind='safety' if case['parameters']['NEGATIVE'] else 'cover'
    plan=json.loads((out/'encoding-plan.json').read_text());model=(out/'model.smt2').read_text()
    targets=lift_targets(case,out,inventory,(out/(kind+'.log')).read_text());records=[]
    expected_captures=json.loads((out/(kind+'-encoding.json')).read_text())['captures']
    if set(expected_captures)!=set(targets):raise ValueError('uncredited or missing captured trace')
    for name,goals in sorted(targets.items()):
        path=ROOT/name;capture=json.loads(path.read_text());query,audit=encoding.lift_query(model,plan,capture,goals)
        query_path=path.with_suffix('.lift.smt2');audit_path=path.with_suffix('.lift.json');log_path=path.with_suffix('.lift.log')
        audit_text=json.dumps(audit,indent=2,sort_keys=True)+'\n'
        if create:query_path.write_text(query);audit_path.write_text(audit_text)
        if query_path.read_text()!=query or audit_path.read_text()!=audit_text:raise ValueError('original trace lift query/audit changed')
        command=[str(ROOT/'.tools/formal/bin/z3'),'memory_max_size=1536','-smt2',relative(query_path)]
        if create:
            execution=run(command,log_path,timeout,elaboration=True)
            write(path.with_suffix('.lift-execution.json'),execution)
        else:execution=json.loads(path.with_suffix('.lift-execution.json').read_text())
        result=encoding.inspect_lift(check_command(execution,command,0),query)
        records.append({'capture':filemeta(path),'query':filemeta(query_path),'audit':filemeta(audit_path),
                        'execution_file':filemeta(path.with_suffix('.lift-execution.json')),'execution':execution,'result':result})
    return records

def check_command(meta,expected,code):
    command=meta['command']
    # Archived executions may move checkout directories. Only an absolute
    # executable checkout prefix is relocatable; all remaining argv are exact.
    executable=Path(expected[0]).relative_to(ROOT).as_posix() if Path(expected[0]).is_absolute() else None
    matched=(command[0].startswith('/') and command[0].endswith('/'+executable)) if executable else command[0]==expected[0]
    if not matched or command[1:]!=expected[1:]:
        raise ValueError('formal command changed')
    if expected[0].endswith('/yowasp-yosys'):
        directory=PurePosixPath(re.search(r'write_smt2 -wires (\S+)',expected[-1]).group(1)).parent
        log_name='elaborate.log';limit=2*1024**3
    elif expected[0].endswith('/z3'):
        directory=PurePosixPath(expected[-1]).parent;log_name=PurePosixPath(expected[-1]).stem+'.log';limit=(2*1024**3 if 'memory_max_size=1536' in expected else 6656*1024**2)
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
    if failed.count('Solver: z3')!=1 or failed.count('Status: FAILED')!=1 or re.search(r'Status: (PASSED|PREUNSAT|UNKNOWN)',failed):
        raise ValueError('cursor corruption did not fail exactly')
    for action in ('assumptions','assertions'):
        if checked_steps(failed,action)!=list(range(18)):raise ValueError('cursor corruption failed at wrong state')
    failures=re.findall(r'Assert (.+) failed: (.+)',failed)
    expected_location=relative(out/'cursor-corrupt.smtc')+':36'
    expected_expression='(and (= [cycle] (_ bv17 6)) (= [dut.delivery.priority_q] (_ bv5 32)))'
    if failures!=[(expected_location,expected_expression)] or len(re.findall(r'Assert .*failed',failed))!=1:
        raise ValueError('cursor corruption failed unintended assertion')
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
    check_invariant(record,out,invocation)
    check_encoding_lemma(record,out,invocation)
    safety=check_command(record['safety'],invocation['safety'],1 if negative else 0)
    check_encoding_execution(record,out,'safety',1 if negative else 0)
    if negative:
        if safety.count('Solver: z3')!=1 or safety.count('Status: FAILED')!=1 or re.search(r'Status: (PASSED|PREUNSAT|UNKNOWN)',safety):raise ValueError('checker negative lacks exact failure')
        failed=re.findall(r'Assert failed in (.+)',safety)
        if len(failed)!=1 or failed[0]!='cpu14_formal_issue: '+inventory['assertions'][case['failure_label']]['cell']:raise ValueError('checker negative failed an unintended assertion')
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
        check_encoding_execution(record,out,'cover',0)
        if cover.count('Solver: z3')!=1 or cover.count('Status: PASSED')!=1 or re.search(r'Status: (FAILED|PREUNSAT|UNKNOWN)|Unreached cover',cover):raise ValueError('cover command lacks exact pass')
        cover_witnesses(record,case,out,cover,inventory)
    if record['original_trace_lifts']!=prepare_lifts(case,out,inventory,False):raise ValueError('original-model trace lift receipt differs')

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
    record['model']=filemeta(out/'model.smt2');write(out/'elaboration.json',record)
    record['properties']=model_inventory(case,out)
    record['projection']=prepare_projection(out,True)
    write(out/'elaboration.json',record)
    if elaborate_only:return record
    record['invariant']=prepare_invariant(out,True)
    record['encoding']=prepare_encoding(out,True)
    print('ISSUE_CURSOR',case['name'],flush=True)
    record['cursor']=run(invocation['cursor'],out/'cursor.log',timeout)
    record['cursor_negative']=run(invocation['cursor_negative'],out/'cursor-negative.log',timeout,1)
    record['cursor_witness']=filemeta(out/'cursor-corrupt.vcd');check_projection(record,out,invocation)
    print('ISSUE_INVARIANT',case['name'],flush=True)
    record['invariant_proof']=run(invocation['invariant'],out/'invariant-unrolled.log',timeout,elaboration=True)
    record['invariant_witness']=invariant.inspect_unrolled_log((out/'invariant-unrolled.log').read_text(),
        json.loads((out/'invariant-candidates.json').read_text()),json.loads((out/'invariant-unrolling.json').read_text()))
    check_invariant(record,out,invocation);write(out/'proof-attempt.json',record)
    print('ISSUE_ENCODING_EQUIVALENCE',case['name'],flush=True)
    record['encoding_proof']=run(invocation['encoding'],out/'encoding-proof.log',timeout,elaboration=True)
    record['encoding_witness']=encoding.inspect_log((out/'encoding-proof.log').read_text(),json.loads((out/'encoding-plan.json').read_text()))
    check_encoding_lemma(record,out,invocation);write(out/'proof-attempt.json',record)
    negative=bool(case['parameters']['NEGATIVE'])
    print('ISSUE_NEGATIVE' if negative else 'ISSUE_SAFETY',case['name'],flush=True)
    record['safety']=run(invocation['safety'],out/'safety.log',timeout,1 if negative else 0)
    record['safety_encoding']=encoding_artifacts(out,'safety')
    write(out/'proof-attempt.json',record)
    if negative:record['witness']=filemeta(out/'failure.vcd')
    else:
        print('ISSUE_COVER',case['name'],flush=True)
        record['cover']=run(invocation['cover'],out/'cover.log',timeout)
        record['cover_encoding']=encoding_artifacts(out,'cover')
        write(out/'proof-attempt.json',record)
        emitted=re.findall(r'Writing trace to VCD file: (.+)',(out/'cover.log').read_text())
        record['witnesses']=[filemeta(ROOT/p) for p in sorted(set(emitted))]
    print('ISSUE_ORIGINAL_TRACE_LIFT',case['name'],flush=True)
    record['original_trace_lifts']=prepare_lifts(case,out,record['properties'],True,timeout)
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
        for item in record['invariant']['artifacts'].values():paths.add(item['path'])
        for item in record['encoding']['artifacts'].values():paths.add(item['path'])
        for kind in ('safety','cover'):
            for item in record.get(kind+'_encoding',{}).values():paths.add(item['path'])
        for lift in record['original_trace_lifts']:
            for key in ('capture','query','audit','execution_file'):paths.add(lift[key]['path'])
            paths.add(lift['execution']['log'])
        for step in ('elaborate','cursor','cursor_negative','invariant_proof','encoding_proof','safety','cover'):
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
        'auxiliary_invariant_lemmas':len(records),'auxiliary_invariant_controls':len(records),'invariant_nonvacuity_checks':3*len(records),
        'auxiliary_encoding_equivalences':len(records),'auxiliary_encoding_controls':len(records),'encoding_nonvacuity_checks':len(records),
        'original_trace_lifts':sum(len(r['original_trace_lifts']) for r in records),
        'lifted_cover_goals':sum(sum(x['result']['target_count'] for x in r['original_trace_lifts']) for r in positive),
        'lifted_checker_controls':len(negative),
        'preflights':preflights,'cases':[{**filemeta(BUILD/r['inputs']['case']['name']/'result.json'),'name':r['inputs']['case']['name'],
            'status':r['status'],'bound':32,'assertions':r['inputs']['case']['assertions'],'covers':0 if r in negative else 6} for r in records],
        'execution_archive':archive(records,preflights,create),
        'reproduce':'python3 cores/cpu14/verification/formal-issue/run.py',
        'limitations':['Finite 32-state bound and reduced two-slot/four-owner ALU scenarios only.',
          'Explicit fair service from cycle12 normally and cycle18 in flush cases; bounded drainage uses that premise.',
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
            'auxiliary_cursor_proofs':5,'auxiliary_cursor_controls':5,'auxiliary_invariant_lemmas':5,'auxiliary_invariant_controls':5,
            'invariant_nonvacuity_checks':15,'preflight_scenarios':7,'preflight_artifacts':28,
            'auxiliary_encoding_equivalences':5,'auxiliary_encoding_controls':5,'encoding_nonvacuity_checks':5,
            'original_trace_lifts':report['original_trace_lifts'],'lifted_cover_goals':24,'lifted_checker_controls':1,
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
