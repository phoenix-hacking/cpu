#!/usr/bin/env python3
"""Run/revalidate actual-RTL bounded proofs. This is tool orchestration, not a CPU model."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import time
import zipfile

HERE=Path(__file__).resolve().parent
ROOT=HERE.parents[3]
BUILD=ROOT/'build/cpu14/formal'
REPORT=HERE/'evidence.json'
EXPECTED_SVA={}


def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def relative(path: Path) -> str:
    return path.relative_to(ROOT).as_posix()


def write(path: Path,data: dict) -> None:
    path.parent.mkdir(parents=True,exist_ok=True)
    path.write_text(json.dumps(data,indent=2,sort_keys=True)+'\n')


def lower_concurrent_assertions(text: str,expected: int) -> tuple[str,list[dict]]:
    """Lower only supported A |=> B properties to the identical clocked $past check.

    The frontend currently rejects these concurrent spellings. No DUT behavior
    or assertion is removed. Unknown SVA syntax fails instead of being ignored.
    """
    transformations=[]
    pattern=re.compile(r'assert property\((.*?)\)(\s*else\s+\$fatal\([^;]*\))?;',re.S)
    def replace(match):
        number=len(transformations)
        body=match.group(1)
        parsed=re.fullmatch(r'@\(posedge clk_i\)\s*disable iff\(!rst_ni\)\s*(.*?)\|=>\s*(.*)',body,re.S)
        if not parsed:
            raise ValueError('unsupported concurrent property: '+body)
        antecedent,consequent=parsed.groups()
        consequent=re.sub(r'\$stable\(([^()]+)\)',r'(\1==$past(\1))',consequent)
        if '$stable' in consequent or '|=>' in consequent:
            raise ValueError('unrecognized nested temporal property')
        replacement=(f'logic formal_past_{number}=0;\n'
                     f'  always_ff @(posedge clk_i) begin formal_past_{number}<=1;\n'
                     f'    if(rst_ni&&formal_past_{number}&&$past(rst_ni)&&$past({antecedent}))\n'
                     f'      assert({consequent}){match.group(2) or ""};\n  end')
        transformations.append({'original':match.group(0),'replacement':replacement})
        return replacement
    result=pattern.sub(replace,text)
    if len(transformations)!=expected or 'assert property' in result:
        raise ValueError('concurrent assertion inventory changed; review required')
    original='repeat(retire_number)head_d=next_slot(head_d);'
    if original in result:
        if result.count(original)!=1:
            raise ValueError('unreviewed runtime repeat')
        replacement=('assert(retire_number>=0&&retire_number<=WIDTH);\n'
                     '      for(int formal_retire_step=0;formal_retire_step<WIDTH;formal_retire_step++)\n'
                     '        if(formal_retire_step<retire_number)head_d=next_slot(head_d);')
        result=result.replace(original,replacement)
        transformations.append({'original':original,'replacement':replacement,
            'refinement':'Runtime repeat equals bounded loop when 0<=retire_number<=WIDTH; this bound is asserted, never assumed.'})
    # Slang cannot assign the first dynamic index of this unpacked matrix.
    # Expand the selected queue write into the equivalent guarded static cases.
    original = """if(chosen>=0)begin
        output_d[p]=queue_d[chosen][0];
        for(int d=0;d<DEPTH-1;d++)queue_d[chosen][d]=queue_d[chosen][d+1];
        queue_d[chosen][DEPTH-1]='0;count_d[chosen]--;
      end"""
    if original in result:
        if result.count(original)!=1:raise ValueError('unreviewed completion selection inventory')
        replacement = """for(int formal_chosen=0;formal_chosen<INPUTS;formal_chosen++)if(chosen==formal_chosen)begin
        output_d[p]=queue_d[formal_chosen][0];
        for(int d=0;d<DEPTH-1;d++)queue_d[formal_chosen][d]=queue_d[formal_chosen][d+1];
        queue_d[formal_chosen][DEPTH-1]='0;count_d[formal_chosen]--;
      end"""
        result=result.replace(original,replacement)
        transformations.append({'original':original,'replacement':replacement,
          'refinement':'chosen is -1 or one of 0..INPUTS-1 by the unchanged selection loop; guarded static cases preserve every array update, with no assumptions.'})
    # The frontend does not lower postfix updates of dynamically indexed
    # unpacked integers. The expression value is discarded in these statements.
    for target in ('reads[home][ns][bank]', 'remote_launches[home]',
                   "remote_launches[int'(selected.home)]", 'reserved_remote[home]'):
        original=target+'++;'
        if original in result:
            replacement=target+'='+target+'+1;'
            occurrences=result.count(original)
            result=result.replace(original,replacement)
            transformations.append({'original':original,'replacement':replacement,
                'occurrences':occurrences,
                'refinement':'Standalone postfix increment equals explicit read-plus-one assignment; no value of the postfix expression is consumed.'})
    return result,transformations


def environment() -> dict:
    env=os.environ.copy()
    env['PYTHONPATH']=str(ROOT/'.tools/formal')
    env['PATH']=str(ROOT/'.tools/formal/bin')+os.pathsep+env.get('PATH','')
    env['LC_ALL']='C'
    return env


def tool_identity(env: dict) -> dict:
    formal=ROOT/'.tools/formal'
    tool_paths=[formal/'bin/yowasp-yosys',formal/'bin/yowasp-yosys-smtbmc',
                formal/'yowasp_runtime/__init__.py',formal/'bin/z3']
    tool_paths+=list(formal.glob('z3/lib/*.so'))
    tool_paths+=list(formal.glob('yowasp_yosys/*.wasm'))
    tool_paths+=list(formal.glob('yowasp_yosys/*.py'))
    tool_paths+=list(formal.glob('wasmtime/linux-x86_64/*.so'))
    tool_paths+=list(formal.glob('yowasp_yosys/share/python3/*.py'))
    if not any(p.suffix=='.wasm' for p in tool_paths):
        raise ValueError('missing pinned formal tools; run formal/bootstrap.sh')
    identities={relative(p):sha(p) for p in sorted(set(tool_paths))}
    regression=HERE/'counter_concat_regression.smt2'
    observed=subprocess.check_output([str(formal/'bin/z3'),'-smt2',str(regression)],env=env,text=True).strip()
    if observed!='unsat':
        raise ValueError('solver failed the independent nested concat/extract arithmetic regression')
    return {'files':identities,'python':sys.version,
            'counter_concat_regression':{'source':relative(regression),'sha256':sha(regression),'result':observed},
            'yosys':subprocess.check_output([str(formal/'bin/yowasp-yosys'),'--version'],cwd=ROOT,env=env,text=True).strip(),
            'solver':subprocess.check_output([str(formal/'bin/z3'),'--version'],env=env,text=True).strip()}


def inputs(case: dict,tools: dict) -> dict:
    files=[ROOT/p for p in case['sources']]
    files += [HERE/f'{case["top"]}.sv',HERE/'run.py',HERE/'cases.json',HERE/'README.md',
              HERE/'requirements-linux-x86_64.txt',HERE/'bootstrap.sh',HERE/'counter_concat_regression.smt2']
    return {'case':case,'source_hashes':{relative(p):sha(p) for p in files},'tools':tools,
            'sva_lowering':'nonoverlap-to-clocked-past-v1',
            'flow':'slang-memorymap-opt-async2sync-smtbmc-z3-qfbv-unroll-v1'}


def lowering(case: dict,out: Path,create: bool) -> tuple[list[str],dict]:
    sources=[];records={}
    for filename in case['sources']:
        original=ROOT/filename
        expected=EXPECTED_SVA.get(original.stem,0)
        lowered,transformations=lower_concurrent_assertions(original.read_text(),expected)
        if transformations:
            generated=out/original.name
            if create:generated.write_text(lowered)
            if generated.read_text()!=lowered:
                raise ValueError('generated RTL differs from exact reviewed assertion lowering')
            records[filename]={'generated':relative(generated),'sha256':sha(generated),
                               'transformations':transformations}
            sources.append(relative(generated))
        else:
            sources.append(filename)
    return sources,records


def commands(case: dict,out: Path,sources: list[str]) -> dict[str,list[str]]:
    smt=out/'model.smt2'
    # JSON receipts sort object keys. Parameter order must not depend on which
    # dictionary (manifest or deserialized receipt) supplied the same values.
    parameters=' '.join(f'-G {key}={case["parameters"][key]}' for key in sorted(case['parameters']))
    script=(f'read_slang --threads 1 --allow-use-before-declare --top {case["top"]} {parameters} -D FORMAL '
             +' '.join(sources+[relative(HERE/f'{case["top"]}.sv')])
             +f'; opt -full; memory_map; opt -full; wreduce; opt -full; async2sync; dffunmap; opt_clean; write_smt2 -wires {relative(smt)}')
    base=[str(ROOT/'.tools/formal/bin/yowasp-yosys-smtbmc'),'-s','z3','--unroll',
          '--logic','QF_BV','-t',str(case['bound']),'--presat','--noprogress']
    return {'elaborate':[str(ROOT/'.tools/formal/bin/yowasp-yosys'),'-Q','-q','-p',script],
            'safety':base+['--dump-vcd',relative(out/'failure.vcd'),relative(smt)],
            'cover':base+['-c','--dump-vcd',relative(out/'cover-%.vcd'),relative(smt)]}


def run_command(command: list[str],log: Path,env: dict,timeout: int,expected_code: int=0) -> dict:
    start=time.monotonic()
    with log.open('w') as stream:
        proc=subprocess.Popen(command,cwd=ROOT,env=env,stdout=stream,stderr=subprocess.STDOUT,start_new_session=True)
        try:
            code=proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            os.killpg(proc.pid,signal.SIGKILL);proc.wait()
            raise ValueError(f'formal command timed out; see {relative(log)}')
        except KeyboardInterrupt:
            os.killpg(proc.pid,signal.SIGTERM);proc.wait()
            raise
    if code!=expected_code:
        raise ValueError(f'formal command failed ({code}); see {relative(log)}')
    return {'command':command,'log':relative(log),'log_sha256':sha(log),
            'exit_code':code,'elapsed_seconds':round(time.monotonic()-start,3)}


def inspect_result(record: dict,current: dict) -> None:
    if record.get('inputs')!=current or record.get('status')!='pass':
        raise ValueError('stale or unsuccessful formal case')
    case=current['case']
    sources,lowered=lowering(case,BUILD/case['name'],False)
    expected_commands=commands(case,BUILD/case['name'],sources)
    if record.get('lowered_rtl')!=lowered:
        raise ValueError('changed assertion lowering or functional RTL')
    for step in ('elaborate','safety','cover'):
        meta=record[step];path=ROOT/meta['log']
        if meta['command']!=expected_commands[step]:
            raise ValueError('changed formal command, solver, logic, bound or property inventory')
        if meta['exit_code']!=0 or sha(path)!=meta['log_sha256']:
            raise ValueError(f'changed {step} log')
    for step in ('safety','cover'):
        text=(ROOT/record[step]['log']).read_text()
        if text.count('Status: PASSED')!=1 or re.search(r'Status: (FAILED|PREUNSAT|UNKNOWN)|Unreached cover',text):
            raise ValueError(f'{step} has no complete accepted result')
        if text.count('Solver: z3')!=1:
            raise ValueError(f'{step} has an unexpected solver')
    safety=(ROOT/record['safety']['log']).read_text()
    expected_steps=list(range(case['bound']))
    for action in ('assertions','assumptions'):
        checked=[int(n) for n in re.findall(r'Checking '+action+r' in step (\d+)\.\.',safety)]
        if checked!=expected_steps:
            raise ValueError(f'safety did not check {action} through the complete bound')
    smt=ROOT/record['smt']['path']
    if smt!=BUILD/case['name']/'model.smt2':
        raise ValueError('formal model path differs from executed command')
    if '(Array ' in smt.read_text():
        raise ValueError('QF_BV requires fully mapped array-free RTL')
    if sha(smt)!=record['smt']['sha256']:
        raise ValueError('changed SMT model')
    covers=re.findall(r'^; yosys-smt2-cover (\S+)',smt.read_text(),re.M)
    if len(covers)!=current['case']['covers']:
        raise ValueError('cover inventory differs from reviewed case')
    if not re.search(r'^; yosys-smt2-assert ',smt.read_text(),re.M):
        raise ValueError('missing safety assertions in emitted RTL model')
    reached=re.findall(r'Reached cover statement in step (\d+) at (.+)',(ROOT/record['cover']['log']).read_text())
    if (len({location for step,location in reached})!=current['case']['covers']
            or any(int(step)>=case['bound'] for step,location in reached)):
        raise ValueError('not every cover reached a concrete witness')
    witnesses=record.get('witnesses',[])
    if not witnesses or any(sha(ROOT/w['path'])!=w['sha256'] for w in witnesses):
        raise ValueError('missing or changed reachability witness')
    emitted=re.findall(r'Writing trace to VCD file: (.+)',(ROOT/record['cover']['log']).read_text())
    if set(emitted)!={w['path'] for w in witnesses}:
        raise ValueError('witness inventory is not the solver-emitted inventory')


def execute(case: dict,tools: dict,env: dict,validate_only: bool,timeout: int) -> dict:
    current=inputs(case,tools);out=BUILD/case['name'];stamp=out/'result.json'
    if stamp.exists():
        record=json.loads(stamp.read_text())
        try:
            inspect_result(record,current)
            print('FORMAL_CURRENT',case['name'],flush=True)
            return record
        except (ValueError,KeyError,OSError):
            if validate_only:raise
    elif validate_only:raise ValueError(f'missing formal result {case["name"]}')
    out.mkdir(parents=True,exist_ok=True)
    sources,lowered=lowering(case,out,True)
    smt=out/'model.smt2'
    invocation=commands(case,out,sources)
    record={'schema_version':1,'status':'pending','inputs':current,'lowered_rtl':lowered}
    print('FORMAL_ELABORATE',case['name'],flush=True)
    record['elaborate']=run_command(invocation['elaborate'],out/'elaborate.log',env,timeout)
    if '(Array ' in smt.read_text():
        raise ValueError('QF_BV requires fully mapped array-free RTL')
    record['smt']={'path':relative(smt),'sha256':sha(smt)}
    print('FORMAL_SAFETY',case['name'],case['bound'],flush=True)
    record['safety']=run_command(invocation['safety'],out/'safety.log',env,timeout)
    print('FORMAL_COVER',case['name'],case['covers'],flush=True)
    record['cover']=run_command(invocation['cover'],out/'cover.log',env,timeout)
    emitted=re.findall(r'Writing trace to VCD file: (.+)',(out/'cover.log').read_text())
    record['witnesses']=[{'path':p,'sha256':sha(ROOT/p)} for p in sorted(set(emitted))]
    record['status']='pass'
    inspect_result(record,inputs(case,tool_identity(env)));write(stamp,record)
    print('FORMAL_PASS',case['name'],flush=True)
    return record


def negative_location(case: dict) -> str:
    source=HERE/f'{case["top"]}.sv'
    matches=[n for n,line in enumerate(source.read_text().splitlines(),1)
             if case['failure_label']+':' in line]
    if len(matches)!=1:raise ValueError('negative assertion label must identify exactly one source assertion')
    return relative(source)+':'+str(matches[0])+'.'


def inspect_negative(record: dict,current: dict) -> None:
    if record.get('inputs')!=current or record.get('status')!='expected_failure':
        raise ValueError('stale or unsuccessful checker negative')
    case=current['case'];out=BUILD/case['name']
    sources,lowered=lowering(case,out,False)
    expected=commands(case,out,sources)
    if record.get('lowered_rtl')!=lowered:raise ValueError('changed checker-negative RTL lowering')
    for step,command,code in [('elaborate',expected['elaborate'],0),('negative',expected['safety'],1)]:
        meta=record[step]
        if meta['command']!=command or meta['exit_code']!=code or sha(ROOT/meta['log'])!=meta['log_sha256']:
            raise ValueError('changed checker-negative tool, command, exit or log')
    smt=ROOT/record['smt']['path']
    if smt!=out/'model.smt2' or sha(smt)!=record['smt']['sha256'] or '(Array ' in smt.read_text():
        raise ValueError('changed or array-bearing checker-negative model')
    text=(ROOT/record['negative']['log']).read_text()
    if text.count('Status: FAILED')!=1 or re.search(r'Status: (PASSED|PREUNSAT|UNKNOWN)|Unreached cover',text):
        raise ValueError('checker negative lacks exact solver failure')
    if text.count('Solver: z3')!=1:raise ValueError('unexpected checker-negative solver')
    failures=re.findall(r'^.*Assert failed in (.+)$',text,re.M)
    if len(failures)!=1 or negative_location(case) not in failures[0]:
        raise ValueError('checker negative failed an unintended or additional assertion')
    assertions=[int(n) for n in re.findall(r'Checking assertions in step (\d+)\.\.',text)]
    assumptions=[int(n) for n in re.findall(r'Checking assumptions in step (\d+)\.\.',text)]
    if not assertions or assertions!=list(range(assertions[-1]+1)) or assumptions!=assertions or assertions[-1]>=case['bound']:
        raise ValueError('incomplete checker-negative solver checks')
    trace=record.get('witness',{})
    if trace.get('path')!=relative(out/'failure.vcd') or sha(ROOT/trace['path'])!=trace.get('sha256'):
        raise ValueError('missing or changed checker-negative counterexample')
    if re.findall(r'Writing trace to VCD file: (.+)',text)!=[trace['path']]:
        raise ValueError('checker-negative trace is not the solver-emitted witness')


def execute_negative(case: dict,tools: dict,env: dict,validate_only: bool,timeout: int) -> dict:
    current=inputs(case,tools);out=BUILD/case['name'];stamp=out/'result.json'
    if stamp.exists():
        record=json.loads(stamp.read_text())
        try:
            inspect_negative(record,current)
            print('FORMAL_NEGATIVE_CURRENT',case['name'],flush=True)
            return record
        except (ValueError,KeyError,OSError):
            if validate_only:raise
    elif validate_only:raise ValueError('missing checker negative '+case['name'])
    out.mkdir(parents=True,exist_ok=True)
    sources,lowered=lowering(case,out,True);invocation=commands(case,out,sources)
    record={'schema_version':1,'status':'pending','inputs':current,'lowered_rtl':lowered}
    print('FORMAL_NEGATIVE_ELABORATE',case['name'],flush=True)
    record['elaborate']=run_command(invocation['elaborate'],out/'elaborate.log',env,timeout)
    smt=out/'model.smt2';record['smt']={'path':relative(smt),'sha256':sha(smt)}
    print('FORMAL_NEGATIVE_CHECK',case['name'],flush=True)
    record['negative']=run_command(invocation['safety'],out/'negative.log',env,timeout,expected_code=1)
    witness=out/'failure.vcd';record['witness']={'path':relative(witness),'sha256':sha(witness)}
    record['status']='expected_failure'
    inspect_negative(record,inputs(case,tool_identity(env)));write(stamp,record)
    print('FORMAL_NEGATIVE_PASS',case['name'],flush=True)
    return record


def preserve_execution(records: list[dict],validate_only: bool) -> dict:
    paths=set()
    for record in records:
        case=record['inputs']['case'];paths.add(relative(BUILD/case['name']/'result.json'))
        paths.add(record['smt']['path'])
        for step in ('elaborate','safety','cover','negative'):
            if step in record:paths.add(record[step]['log'])
        for item in record['lowered_rtl'].values():paths.add(item['generated'])
        for item in record.get('witnesses',[]):paths.add(item['path'])
        if 'witness' in record:paths.add(record['witness']['path'])
    inventory={p:{'sha256':sha(ROOT/p),'bytes':(ROOT/p).stat().st_size} for p in sorted(paths)}
    archive=HERE/'evidence-run.zip'
    if not validate_only:
        temporary=archive.with_suffix('.zip.tmp')
        with zipfile.ZipFile(temporary,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=9) as output:
            for path in sorted(paths):
                info=zipfile.ZipInfo(path,date_time=(2000,1,1,0,0,0));info.compress_type=zipfile.ZIP_DEFLATED
                output.writestr(info,(ROOT/path).read_bytes())
        temporary.replace(archive)
    with zipfile.ZipFile(archive) as saved:
        if len(saved.namelist())!=len(paths) or set(saved.namelist())!=paths:
            raise ValueError('formal archive inventory differs from accepted execution files')
        for name in sorted(paths):
            content=saved.read(name)
            if len(content)!=inventory[name]['bytes'] or hashlib.sha256(content).hexdigest()!=inventory[name]['sha256']:
                raise ValueError('formal archive bytes differ from accepted execution file '+name)
    return {'path':relative(archive),'sha256':sha(archive),'bytes':archive.stat().st_size,
            'members':inventory,'member_count':len(paths)}


def main() -> int:
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--case',action='append')
    parser.add_argument('--validate',action='store_true')
    parser.add_argument('--timeout',type=int,default=600)
    args=parser.parse_args()
    try:
        manifest=json.loads((HERE/'cases.json').read_text())
        cases=manifest['cases'];negatives=manifest['negatives'];names=[c['name'] for c in cases+negatives]
        if len(set(names))!=len(names) or (args.case and not set(args.case)<=set(names)):
            raise ValueError('unknown or duplicate formal cases')
        env=environment();tools=tool_identity(env)
        selected=[c for c in cases if not args.case or c['name'] in args.case]
        selected_negatives=[c for c in negatives if not args.case or c['name'] in args.case]
        results=[execute(c,tools,env,args.validate,args.timeout) for c in selected]
        negative_results=[execute_negative(c,tools,env,args.validate,args.timeout) for c in selected_negatives]
        if len(selected)+len(selected_negatives)!=len(cases)+len(negatives):
            print('FORMAL_PARTIAL',len(selected)+len(selected_negatives),'of',len(cases)+len(negatives),'no graduation certificate written')
            return 0
        sources={};cells={};case_results=[]
        final_tools=tool_identity(env)
        for record in results:
            case=record['inputs']['case']
            inspect_result(record,inputs(case,final_tools))
            sources.update(record['inputs']['source_hashes'])
            cells[case['group']+'/'+case['name']+'/safety']=1
            for n in range(case['covers']):cells[case['group']+'/'+case['name']+'/cover'+str(n)]=1
            case_results.append({'name':case['name'],'status':'pass','bound':case['bound'],
                'covers':case['covers'],'parameters':case['parameters'],
                'result':relative(BUILD/case['name']/'result.json'),
                'result_sha256':sha(BUILD/case['name']/'result.json'),
                'safety':{'status':'pass','bound':case['bound'],'log':record['safety']['log'],
                          'log_sha256':record['safety']['log_sha256']},
                'cover':{'status':'pass','bound':case['bound'],'reached':case['covers'],
                         'log':record['cover']['log'],'log_sha256':record['cover']['log_sha256'],
                         'witnesses':record['witnesses']}})
        negative_rows=[]
        for record in negative_results:
            case=record['inputs']['case'];inspect_negative(record,inputs(case,final_tools))
            sources.update(record['inputs']['source_hashes'])
            negative_rows.append({'name':case['name'],'status':'expected_failure',
              'bound':case['bound'],'failure_label':case['failure_label'],
              'result':relative(BUILD/case['name']/'result.json'),
              'result_sha256':sha(BUILD/case['name']/'result.json'),
              'log':record['negative']['log'],'log_sha256':record['negative']['log_sha256'],
              'witness':record['witness']})
        evidence={'schema_version':1,'cpu':14,'kind':'actual_rtl_bounded_formal','status':'pass',
            'scope':manifest['scope'],'source_hashes':sources,'tool_identity':tools,
            'cases':case_results,'cells':cells,'defined':len(cells),'unhit':[],
            'safety_cases':len(cases),'reached_covers':sum(c['covers'] for c in cases),
            'checker_negatives':negative_rows,'checker_negative_count':len(negative_rows),
            'reproduce':'python3 cores/cpu14/verification/formal/run.py',
            'limitations':['Finite bounds and listed reduced parameter configurations only.',
                'Harnesses exercise documented finite ownership scenarios with arbitrary data and handshake stalls.',
                'Operand-fabric, bank arbitration and completion-buffer checks are separate actual-RTL proofs; no monolithic or unbounded whole-core theorem.']}
        evidence['execution_archive']=preserve_execution(results+negative_results,args.validate)
        if args.validate:
            if not REPORT.exists() or json.loads(REPORT.read_text())!=evidence:
                raise ValueError('formal certificate differs from current independently revalidated case records')
        else:write(REPORT,evidence)
        print(f'CPU14_FORMAL_PASS safety={len(cases)} covers={evidence["reached_covers"]} negatives={len(negative_rows)} cells={len(cells)}')
        return 0
    except (ValueError,OSError,KeyError,subprocess.SubprocessError) as exc:
        print('FAIL CPU14 formal:',exc,file=sys.stderr);return 1


if __name__=='__main__':raise SystemExit(main())
