#!/usr/bin/env python3
"""Prove CPU10 recovery progress implications on the frozen source transition."""
from __future__ import annotations
import argparse, copy, gzip, importlib.util, json, re, subprocess
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve()
spec=importlib.util.spec_from_file_location('cpu10_progress_frozen',ROOT/'tools/cpu10-backlog7-formal.py')
base=importlib.util.module_from_spec(spec);spec.loader.exec_module(base)
OUT=base.OUT/'progress';BUILD=base.BUILD/'progress'
read,write,sha,digest,rel=base.read,base.write,base.sha,base.digest,base.rel
TOP='cpu10_backlog7_properties';STATE='|'+TOP+'_s|'
SPECS=['early-redirect-completes-owner','full-flush-drains']
ADAPTER_SHA256='3ab59d7fa9808e8f529870868dca27477b5d61f727508c94310e4c19cb59f75e'
SCOPE=('Two exact implications on the frozen arbitrary-state CPU10 source model under its unchanged '
 '26-conjunct current-state invariant and input-domain premise: every early branch redirect newly '
 'completes the matching surviving branch owner, and external/retirement full flush empties the ROB. '
 'Each antecedent is satisfiable before its negated implication is proved unsatisfiable. '
 'These are one-transition lemmas for the separately stated fair-service drain composition, '
 'not standalone liveness or reset-reachability proofs.')

def inputs():return base.inputs()|{rel(SELF):sha(SELF),rel(OUT/'README.md'):sha(OUT/'README.md')}
def bare(text):return re.sub(r'//[^\n]*|/\*.*?\*/','',text,flags=re.S)
def declarations(text,name):
    rows=re.findall(r'typedef\s+struct\s+packed\s*\{([^{}]*)\}\s*'+re.escape(name)+r'\s*;',bare(text),re.S)
    if len(rows)!=1:raise ValueError('Ambiguous packed declaration '+name)
    return [s.strip() for s in rows[0].split(';') if s.strip()]
def layouts():
    pkg=(ROOT/'cores/cpu10/rtl/cpu08_pkg.sv').read_text();rtl=(ROOT/base.RTL).read_text()
    enum=re.findall(r'typedef\s+enum\s+logic\s*\[2:0\]\s*\{([^{}]*)\}\s*op_kind_t\s*;',bare(pkg))
    names=['OP_ALU','OP_MDU','OP_FP','OP_CONTROL','OP_SERIAL']
    if len(enum)!=1 or [s.strip() for s in enum[0].split(',')]!=names:raise ValueError('Changed operation kind encoding')
    types={'logic':{'width':1,'fields':{}},'op_kind_t':{'width':3,'fields':{}}}
    for name,source in [('uop_t',pkg),('result_t',pkg),('entry_t',rtl)]:
        fields=[]
        for line in declarations(source,name):
            m=re.fullmatch(r'(\w+)\s*((?:\[\d+:\d+\]\s*)*)\s+([\w\s,]+)',line)
            if not m or m[1] not in types:raise ValueError('Unsupported packed field '+line)
            width=types[m[1]]['width']
            dims=re.findall(r'\[(\d+):(\d+)\]',m[2])
            for hi,lo in dims:width*=abs(int(hi)-int(lo))+1
            ns=[s.strip() for s in m[3].split(',')]
            if not all(re.fullmatch(r'[a-zA-Z_]\w*',n) for n in ns):raise ValueError('Malformed packed field names')
            fields.extend((n,m[1],width,dims) for n in ns)
        offset=0;result={}
        for field,kind,width,dims in reversed(fields):
            if field in result:raise ValueError('Duplicate packed field')
            result[field]={'lo':offset,'hi':offset+width-1,'width':width,'type':kind}
            if not dims:
                for child,c in types[kind]['fields'].items():
                    result[field+'.'+child]={'lo':offset+c['lo'],'hi':offset+c['hi'],'width':c['width'],'type':c['type']}
            offset+=width
        types[name]={'width':offset,'fields':dict(sorted(result.items()))}
    if {n:types[n]['width'] for n in ['uop_t','result_t','entry_t']}!={'uop_t':363,'result_t':531,'entry_t':1195}:raise ValueError('Changed packed source geometry')
    return {'operation_kind':{str(i):n for i,n in enumerate(names)},'types':types}

def model():
    row=read(base.OUT/'step-model.json');base.model_check(row,'step')
    raw=gzip.decompress((base.OUT/'step.smt2.gz').read_bytes())
    return raw,{'path':rel(base.OUT/'step.smt2.gz'),'archive_sha256':sha(base.OUT/'step.smt2.gz'),
      'raw_sha256':digest(raw),'raw_bytes':len(raw),'model_receipt':rel(base.OUT/'step-model.json'),
      'model_receipt_sha256':sha(base.OUT/'step-model.json')}
def derivation(raw):
    layout=layouts();text=raw.decode();wires={}
    expected={'dut.queue_q[0]':1195,'dut.queue_q[1]':1195,'dut.queue_d':2390,
      'dut.count_d':32,'dut.transition.retire_flush':1,'redirect':1,'flush':1}
    for name,width in expected.items():
        lines=[s for s in text.splitlines() if s.startswith('(define-fun |'+TOP+'_n '+name+'| ')]
        ty='Bool' if width==1 else '(_ BitVec '+str(width)+')'
        prefix='(define-fun |'+TOP+'_n '+name+'| ((state '+STATE+')) '+ty+' '
        if len(lines)!=1 or not lines[0].startswith(prefix):raise ValueError('Changed or missing source model wire '+name)
        wires[name]={'width':width,'definition':lines[0]}
    for suffix in ['i','h']:
        line='(define-fun |'+TOP+'_'+suffix+'| ((state '+STATE+')) Bool true)'
        if text.splitlines().count(line)!=1:raise ValueError('Changed arbitrary-state source model')
    if len(re.findall(r'^; yosys-smt2-assume ',text,re.M))!=2:raise ValueError('Changed original source premises')
    return {'schema_version':1,'layout':layout,'wires':wires,
      'queue_d_projection':'The two contiguous entry-width halves are considered as an unordered set; no unpacked-array index order is assumed.',
      'premise':'The unmodified cpu10_backlog7_properties_u predicate; neither the original assertion nor next-state invariant is assumed.',
      'model_raw_sha256':digest(raw),'source_hashes':inputs()}
def wire(name):return '(|'+TOP+'_n '+name+'| progress_state)'
def extract(expression,hi,lo):return '((_ extract '+str(hi)+' '+str(lo)+') '+expression+')'
def conjunction(expressions):return '(and '+' '.join(expressions)+')'
def suffix(name,d):
    entry=d['layout']['types']['entry_t'];width=entry['width'];fields=entry['fields']
    def field(expression,key):
        f=fields[key];return extract(expression,f['hi'],f['lo'])
    def one(expression,key):return '(= '+field(expression,key)+' #b1)'
    def zero(expression,key):return '(= '+field(expression,key)+' #b0)'
    lines=['; Exact supplemental projection; all preceding source model bytes are unchanged.',
      '(declare-fun progress_state () '+STATE+')',
      '(assert (|'+TOP+'_h| progress_state))','(assert (|'+TOP+'_i| progress_state))',
      '(assert (|'+TOP+'_u| progress_state))']
    for i in range(2):
        lines+=['(define-fun progress_q'+str(i)+' () (_ BitVec '+str(width)+') '+wire('dut.queue_q['+str(i)+']')+')',
          '(define-fun progress_d'+str(i)+' () (_ BitVec '+str(width)+') '+extract(wire('dut.queue_d'),width*(i+1)-1,width*i)+')']
    if name=='early-redirect-completes-owner':
        antecedent=conjunction([wire('redirect'),'(not '+wire('flush')+')','(not '+wire('dut.transition.retire_flush')+')'])
        matches=[]
        for i in range(2):
            q='progress_q'+str(i)
            for j in range(2):
                nxt='progress_d'+str(j)
                matches.append(conjunction([one(q,'valid'),one(q,'issued'),zero(q,'done'),
                  '(= '+field(q,'uop.kind')+' #b011)',one(nxt,'valid'),one(nxt,'done'),
                  '(= '+field(nxt,'token')+' '+field(q,'token')+')',
                  '(= '+field(nxt,'uop')+' '+field(q,'uop')+')',one(nxt,'metadata.valid'),
                  '(= '+field(nxt,'metadata.token')+' '+field(q,'token')+')',zero(nxt,'metadata.fault'),
                  '(not (= '+field(nxt,'metadata.next_pc')+' '+field(q,'uop.predicted_pc')+'))']))
        consequent='(or '+' '.join(matches)+')'
    elif name=='full-flush-drains':
        antecedent='(or '+wire('flush')+' '+wire('dut.transition.retire_flush')+')'
        consequent=conjunction(['(= '+wire('dut.count_d')+' #x00000000)',zero('progress_d0','valid'),zero('progress_d1','valid')])
    else:raise ValueError('Unknown progress query')
    lines+=['(define-fun progress_antecedent () Bool '+antecedent+')',
      '(define-fun progress_consequent () Bool '+consequent+')',
      '(assert progress_antecedent)', '(echo "CPU10-PROGRESS '+name+'")',
      '(echo "CPU10-PREMISE")','(check-sat)',
      '(assert (not progress_consequent))','(echo "CPU10-IMPLICATION")','(check-sat)',
      '(echo "CPU10-PROGRESS-END")','(exit)']
    return ('\n'.join(lines)+'\n').encode()
def query(name,raw,d):return raw+suffix(name,d)
def command(name):return [rel(base.PYTHON),rel(SELF),'worker','--name',name]
def identity(name,raw,d,m):
    b=query(name,raw,d)
    return {'model':m,'path':rel(BUILD/(name+'.smt2')),'sha256':digest(b),'bytes':len(b),
      'projection':rel(OUT/(name+'.smt2')),'projection_sha256':digest(suffix(name,d))}
def prepare():
    OUT.mkdir(parents=True,exist_ok=True);BUILD.mkdir(parents=True,exist_ok=True)
    raw,m=model();d=derivation(raw);write(OUT/'derivation.json',d)
    for name in SPECS:
        (OUT/(name+'.smt2')).write_bytes(suffix(name,d));(BUILD/(name+'.smt2')).write_bytes(query(name,raw,d))
    write(OUT/'prepared.json',{'cpu':10,'status':'prepared','requirements_closed':[],'source_hashes':inputs(),
      'model':m,'derivation_sha256':sha(OUT/'derivation.json'),'queries':{n:identity(n,raw,d,m) for n in SPECS}})
    print('PREPARED CPU10 progress: byte-identical frozen model, source-derived packed projections; no closure')
def prepare_check():
    raw,m=model();d=derivation(raw)
    if read(OUT/'derivation.json')!=d:raise ValueError('Changed source/bit-layout derivation')
    for name in SPECS:
        if (OUT/(name+'.smt2')).read_bytes()!=suffix(name,d):raise ValueError('Changed supplemental implication/premise')
    expected={'cpu':10,'status':'prepared','requirements_closed':[],'source_hashes':inputs(),
      'model':m,'derivation_sha256':sha(OUT/'derivation.json'),'queries':{n:identity(n,raw,d,m) for n in SPECS}}
    if read(OUT/'prepared.json')!=expected:raise ValueError('Changed exact progress preparation')
    return raw,m,d,expected
def run_check(row,name,prepared):
    ident=prepared['queries'][name];log=OUT/(name+'.log');text=log.read_text()
    expected_output='CPU10-PROGRESS '+name+'\nCPU10-PREMISE\nsat\nCPU10-IMPLICATION\nunsat\nCPU10-PROGRESS-END\n'
    if row.get('name')!=name or row.get('kind')!='progress' or row.get('command')!=command(name) or row.get('exit_code')!=0:raise ValueError('Wrong progress query invocation/result')
    if row.get('source_hashes')!=inputs() or row.get('input_before')!=ident or row.get('input_after')!=ident or row.get('log_sha256')!=sha(log):raise ValueError('Changed progress proof input/output')
    if row.get('results')!=['sat','unsat']:raise ValueError('Incomplete or vacuous progress implication')
    if not isinstance(row.get('solver_version'),str) or 'Yices 2.6.5' not in row['solver_version'] or not re.fullmatch('[0-9a-f]{64}',row.get('solver_sha256','')):raise ValueError('Unrecorded solver identity')
    if row.get('adapter_sha256')!=ADAPTER_SHA256:raise ValueError('Changed exact unrolling adapter')
    archive=OUT/(name+'-unrolled.smt2.gz');stream=gzip.decompress(archive.read_bytes())
    if row.get('unrolled')!={'archive':rel(archive),'archive_sha256':sha(archive),'raw_sha256':digest(stream),'raw_bytes':len(stream)}:raise ValueError('Changed actual solver input stream')
    if stream.count(b'(check-sat)')!=2 or b'(set-logic QF_BV)' not in stream or b'(_ BitVec 64)' not in stream:raise ValueError('Changed one-state unrolled solver input')
    prefix='COMMAND '+json.dumps(command(name))+'\nINPUT '+json.dumps(ident,sort_keys=True)+'\nSOLVER '+json.dumps({'version':row['solver_version'],'sha256':row['solver_sha256'],'adapter_sha256':ADAPTER_SHA256},sort_keys=True)+'\n'
    if text!=prefix+expected_output:raise ValueError('Incomplete, changed or noncanonical progress solver log')
    if not row.get('started_utc') or not row.get('finished_utc') or row['started_utc']>row['finished_utc']:raise ValueError('Missing progress execution interval')
    return row
def execute(resume=False):
    raw,m,d,prepared=prepare_check();BUILD.mkdir(parents=True,exist_ok=True)
    for name in SPECS:
        receipt=OUT/(name+'-run.json')
        if resume and receipt.exists() and read(receipt).get('source_hashes')==inputs():
            run_check(read(receipt),name,prepared);print('REUSE '+name,flush=True);continue
        p=BUILD/(name+'.smt2');p.write_bytes(query(name,raw,d));ident=identity(name,raw,d,m)
        if sha(p)!=ident['sha256']:raise ValueError('Progress query file changed')
        before=inputs();cmd=command(name);log=OUT/(name+'.log');start=base.now()
        version=subprocess.check_output([str(base.TOOL/'bin/yices-smt2'),'--version'],text=True).strip();toolhash=sha(base.TOOL/'bin/yices-smt2')
        print('SOLVE '+name,flush=True)
        with log.open('w') as f:
            f.write('COMMAND '+json.dumps(cmd)+'\nINPUT '+json.dumps(ident,sort_keys=True)+'\nSOLVER '+json.dumps({'version':version,'sha256':toolhash,'adapter_sha256':ADAPTER_SHA256},sort_keys=True)+'\n');f.flush()
            run=subprocess.run(cmd,cwd=ROOT,env=base.environment(),stdout=f,stderr=subprocess.STDOUT,timeout=210)
        if sha(p)!=ident['sha256'] or inputs()!=before:raise ValueError('Progress inputs changed while solving')
        stream=(BUILD/(name+'-unrolled.smt2')).read_bytes();archive=OUT/(name+'-unrolled.smt2.gz');archive.write_bytes(gzip.compress(stream,mtime=0))
        row={'name':name,'kind':'progress','command':cmd,'exit_code':run.returncode,'input_before':ident,'input_after':identity(name,raw,d,m),
          'source_hashes':before,'log_sha256':sha(log),'results':re.findall(r'^(sat|unsat|unknown)$',log.read_text(),re.M),
          'solver_version':version,'solver_sha256':toolhash,'adapter_sha256':ADAPTER_SHA256,
          'unrolled':{'archive':rel(archive),'archive_sha256':sha(archive),'raw_sha256':digest(stream),'raw_bytes':len(stream)},
          'started_utc':start,'finished_utc':base.now()}
        write(receipt,row);run_check(row,name,prepared);print('PASS '+name+' (antecedent SAT, negated implication UNSAT)',flush=True)
    result=expected(prepared);write(OUT/'results.json',result);check()
def expected(prepared):
    rows=[run_check(read(OUT/(n+'-run.json')),n,prepared) for n in SPECS]
    cells={k+'/'+n:1 for n in SPECS for k in ['antecedent-satisfiable','implication']}
    return {'schema_version':1,'cpu':10,'status':'progress-pass','requirements_closed':[],
      'scope':SCOPE,'source_hashes':inputs(),'cells':cells,'defined':len(cells),'unhit':[],
      'runs':rows,'model':prepared['model'],'derivation_sha256':sha(OUT/'derivation.json'),
      'composition':'With no new allocation, stable completed identity and owner conservation bound early branch redirects by the number of incomplete live owners (at most two); full flush empties the queue. The existing rank/readiness/retention/RR lemmas then compose with explicit service fairness.'}
def check(quiet=False):
    raw,m,d,prepared=prepare_check();wanted=expected(prepared);result=read(OUT/'results.json')
    if result!=wanted:raise ValueError('Progress certificate differs from fully revalidated exact queries')
    if not quiet:print('PASS CPU10 supplemental progress: 2 satisfiable antecedents + 2 source-transition implications; fairness remains explicit')
    return result
def self_test():
    data=check(True);raw,m,d,prepared=prepare_check();count=0
    for row,name in zip(data['runs'],SPECS):
        for key,value in [('name','other'),('kind','simulation'),('command',[]),('exit_code',99),('source_hashes',{}),('input_before',{}),('input_after',{}),('log_sha256','0'*64),('results',['unsat','unsat']),('solver_version','other'),('solver_sha256','bad'),('adapter_sha256','0'*64),('unrolled',{}),('started_utc','')]:
            bad=copy.deepcopy(row);bad[key]=value
            try:run_check(bad,name,prepared)
            except (ValueError,KeyError,TypeError,IndexError):count+=1
            else:raise ValueError('Damaged progress certificate accepted')
    for name in SPECS:
        original=(OUT/(name+'.smt2')).read_bytes()
        if original!=suffix(name,d) or b'(assert (|'+TOP.encode()+b'_u| progress_state))' not in original:raise ValueError('Missing exact original invariant premise')
        if original.count(b'(check-sat)')!=2 or b'(assert (not progress_consequent))' not in original:raise ValueError('Wrong proof polarity')
    print('PASS CPU10 progress damaged-record controls='+str(count))
def worker(name):
    # Use the same pinned Yosys one-state function unroller as the safety proofs.
    # It memoizes each state/function application instead of expanding an
    # exponential uninterpreted-function tree inside the solver frontend.
    import smtio
    if sha(Path(smtio.__file__))!=ADAPTER_SHA256:raise ValueError('Unexpected Yosys unroller bytes')
    path=BUILD/(name+'.smt2');raw,m=model();d=derivation(raw)
    if path.read_bytes()!=query(name,raw,d):raise ValueError('Worker received a changed source transition/query')
    options=smtio.SmtOpts();options.solver='yices';options.unroll=True;options.logic='QF_BV';options.timeout=180;options.timeinfo=False
    with (BUILD/(name+'-unrolled.smt2')).open('w') as f:
        options.debug_file=f;smt=smtio.SmtIo(options)
        for line in path.read_text().splitlines():
            if line.startswith('(echo '):
                print(json.loads(line[6:-1]),flush=True)
            else:
                smt.write(line)
                if line=='(check-sat)':print(smt.read(),flush=True)
        smt.wait()
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['prepare','prepare-check','queries','check','self-test','worker']);p.add_argument('--resume',action='store_true');p.add_argument('--name',choices=SPECS);a=p.parse_args()
    if a.action=='prepare':prepare()
    elif a.action=='prepare-check':prepare_check();print('PASS CPU10 exact progress preparation')
    elif a.action=='queries':execute(a.resume)
    elif a.action=='check':check()
    elif a.action=='worker':worker(a.name)
    else:self_test()
