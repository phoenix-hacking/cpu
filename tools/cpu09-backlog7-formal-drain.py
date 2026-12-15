#!/usr/bin/env python3
"""Compose frozen CPU9 safety proofs with an input-constrained drain witness.

Only an existential cover query receives the external service schedule. The
source transition relation, safety premises, and progress implications are frozen.
"""
from __future__ import annotations
import argparse, copy, gzip, importlib.util, json, re, shutil, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SELF = Path(__file__).resolve()
spec = importlib.util.spec_from_file_location('cpu09_frozen_completion', ROOT/'tools/cpu09-backlog7-formal-completion.py')
frozen = importlib.util.module_from_spec(spec)
spec.loader.exec_module(frozen)
base = frozen.base
OUT, SCOPE = base.OUT, frozen.SCOPE
WITNESS, BUILD = OUT/'drain', base.BUILD/'drain'
NAME = 'cover-10-six-owner-drain'
read, write, sha, digest, rel = base.read, base.write, base.sha, base.digest, base.rel
PARTITIONS = {
    'inductive-15-held-payload-and-class': 'held-payload',
    'consequence-00-captured-value-retention': 'retained',
    'consequence-01-matching-value-delivery': 'delivered',
    'consequence-03-stable-instruction-identity': 'identity',
    'consequence-04-stalled-request-retention': 'holds',
}
PINS = {'program_kind': (3, 0), 'symbolic_data': (8, 0xA5), 'offer': (2, 3),
        'accept_unit': (5, 31), 'complete_unit': (5, 31), 'commit': (1, 1), 'flush': (1, 0)}


def schedule():
    lines = ['# Input-only restrictions for an existential cover, never safety.', 'always']
    for name, (width, value) in PINS.items():
        expression = ('true' if value else 'false') if width == 1 else '#b'+format(value, f'0{width}b')
        lines.append(f'assume (= [{name}] {expression})')
    return '\n'.join(lines)+'\n'


def inputs():
    return frozen.inputs() | {rel(p): sha(p) for p in (SELF, WITNESS/'README.md', WITNESS/'schedule.smtc')}


def model_identity():
    archive = OUT/'cover-10.smt2.gz'
    raw = gzip.decompress(archive.read_bytes())
    original = gzip.decompress((OUT/'reach.smt2.gz').read_bytes()).decode()
    if raw.decode() != base.project_cover(original, 10):
        raise ValueError('Drain query changed the original source transition or cover predicate')
    if (WITNESS/'schedule.smtc').read_text() != schedule():
        raise ValueError('Drain constraints changed or constrain internal state')
    return {'path': rel(BUILD/'cover-10.smt2'), 'bytes': len(raw), 'sha256': digest(raw),
            'archive': rel(archive), 'archive_sha256': sha(archive),
            'schedule': rel(WITNESS/'schedule.smtc'), 'schedule_sha256': sha(WITNESS/'schedule.smtc')}


def observation():
    expected = model_identity()
    path = ROOT/expected['path']
    stat = path.stat()
    if sha(path) != expected['sha256'] or stat.st_size != expected['bytes']:
        raise ValueError('Solver did not consume the original reachability model')
    return expected | {'mtime_ns': stat.st_mtime_ns, 'ctime_ns': stat.st_ctime_ns, 'observed_utc': base.now()}


def command(python):
    return [python, '.tools/formal/yosys-smtbmc', '-s', 'z3', '--unroll', '--logic', 'QF_BV', '--presat',
            '--noprogress', '--timeout', '600', '-c', '-t', '18:19', '--smtc', rel(WITNESS/'schedule.smtc'),
            '--dump-vcd', rel(WITNESS/'six-owner-drain-%.vcd'), rel(BUILD/'cover-10.smt2')]


def trace_summary(path):
    """Read actual reset, allocation, retirement and queue observations."""
    top = 'cpu09_backlog7_reach'
    widths = {'rst': 1, 'sent': 4, 'retired': 4, 'empty': 1, 'witness': 16,
              'allocation': 1272, 'retire0': 707, 'retire1': 707, 'dut.count_q': 32,
              'dut.token_q': 64, 'dut.order_q': 64, 'dut.head_q': 32, 'dut.tail_q': 32,
              'dut.x_q<1>': 64, 'dut.x_q<2>': 64}
    widths.update({key: value[0] for key, value in PINS.items()})
    scopes, ids, values, rows = [], {}, {}, []
    timestamp = None

    def record():
        if set(values) == set(widths):
            if timestamp is None or timestamp % 10:
                raise ValueError('Unexpected formal-step timestamp')
            rows.append({'step': timestamp//10, **values})

    for line in Path(path).read_text().splitlines():
        fields = line.split()
        if not fields: continue
        if fields[0] == '$scope': scopes.append(fields[2])
        elif fields[0] == '$upscope': scopes.pop()
        elif fields[0] == '$var' and scopes and scopes[0] == top:
            name = '.'.join(scopes[1:]+[fields[4]])
            if name in widths:
                if int(fields[2]) != widths[name] or name in ids.values():
                    raise ValueError('Source witness layout changed')
                ids[fields[3]] = name
        elif fields[0].startswith('#'):
            record(); values = {}; timestamp = int(fields[0][1:])
        elif len(fields) == 2 and fields[0].startswith('b') and fields[1] in ids:
            if not set(fields[0][1:]) <= {'0', '1'}: raise ValueError('Undefined witness value')
            values[ids[fields[1]]] = int(fields[0][1:], 2)
    record()
    if set(ids.values()) != set(widths) or len(rows) < 3:
        raise ValueError('Missing source witness observations')
    if [row['step'] for row in rows] != list(range(len(rows))): raise ValueError('Skipped formal steps')
    if rows[0]['rst'] != 0 or any(row['rst'] != 1 for row in rows[1:]): raise ValueError('Missing cold reset')
    for row in rows:
        if any(row[name] != value for name, (_, value) in PINS.items()):
            raise ValueError('Witness violates the declared legal external schedule')
    if [rows[1][key] for key in ('sent','retired','dut.count_q','dut.token_q','dut.order_q')] != [0,0,0,1,0]:
        raise ValueError('Reset did not establish the empty source state')
    allocations, retirements, timeline = [], [], []
    mask64 = (1 << 64)-1
    for row in rows[1:]:
        alloc, retired = [], []
        for lane in (0, 1):
            packed = (row['allocation'] >> (636*(1-lane))) & ((1 << 636)-1)
            if packed >> 635: alloc.append((packed >> 571) & mask64)
            packed = row[f'retire{lane}']
            if packed >> 706:
                if (packed >> 129) & 1: raise ValueError('Drain trace unexpectedly retires a trap')
                retired.append({'order': (packed >> 642) & mask64, 'pc': (packed >> 578) & mask64})
        allocations.extend(alloc); retirements.extend(retired)
        timeline.append({'step': row['step'], 'sent': row['sent'], 'retired': row['retired'],
                         'occupancy': row['dut.count_q'], 'head': row['dut.head_q'], 'tail': row['dut.tail_q'],
                         'allocations': alloc, 'retirements': retired, 'witness_10': bool(row['witness'] & (1 << 10))})
    for before, after, event in zip(rows[1:], rows[2:], timeline):
        born, done = len(event['allocations']), len(event['retirements'])
        if after['sent'] != before['sent']+born or after['retired'] != before['retired']+done:
            raise ValueError('Trace counters do not follow observed handshakes')
        if after['dut.count_q'] != before['dut.count_q']+born-done:
            raise ValueError('Trace loses a live owner')
        if after['dut.token_q'] != before['dut.token_q']+born or after['dut.order_q'] != before['dut.order_q']+done:
            raise ValueError('Discontinuous lifetime or retirement order')
    if allocations != list(range(1, 7)) or retirements != [{'order': n, 'pc': 4*n} for n in range(6)]:
        raise ValueError('Six original owners were not allocated and retired exactly once')
    final = rows[-1]
    if [final[key] for key in ('sent','retired','empty','dut.count_q','dut.token_q','dut.order_q')] != [6,6,1,0,7,6]:
        raise ValueError('Six-owner drain was not reached')
    if not final['witness'] & (1 << 10) or final['dut.x_q<1>'] != (0xA5^5) or final['dut.x_q<2>'] != (0xA5^6):
        raise ValueError('Missing source cover or final youngest-writer values')
    if max(row['dut.count_q'] for row in rows[1:]) != 2: raise ValueError('Full reduced ROB not exercised')
    return {'formal_steps': len(rows), 'cover_step': final['step'], 'allocations': allocations,
            'retirements': retirements, 'peak_occupancy': 2, 'timeline': timeline,
            'final_x1': final['dut.x_q<1>'], 'final_x2': final['dut.x_q<2>']}


def inspect_witness(row):
    expected, cmd = model_identity(), row['command']
    log = WITNESS/'six-owner-drain.log'
    text = log.read_text()
    if not cmd or Path(cmd[0]).name not in ('python','python3') or cmd != command(cmd[0]):
        raise ValueError('Wrong drain solver invocation')
    if row['name'] != NAME or row['exit_code'] != 0 or row['source_hashes'] != inputs() or row['tool_hashes'] != frozen.expected_tools():
        raise ValueError('Wrong or stale drain receipt')
    if row['log_sha256'] != sha(log): raise ValueError('Drain solver log changed')
    for key in ('before','after'):
        item = row[key]
        if {k:item[k] for k in expected} != expected or not isinstance(item['mtime_ns'],int) or not isinstance(item['ctime_ns'],int):
            raise ValueError('Missing exact input-consumption observation')
    if any(row['before'][key] != row['after'][key] for key in expected.keys() | {'mtime_ns','ctime_ns'}) or row['before']['observed_utc'] > row['after']['observed_utc']:
        raise ValueError('Drain input changed during solver execution')
    if not text.startswith('COMMAND '+json.dumps(cmd)+'\nINPUT '+json.dumps(expected,sort_keys=True)+'\n'):
        raise ValueError('Drain log is not bound to the observed model and constraints')
    if re.search(r'Traceback|BrokenPipe|Unexpected|timed out|Unreached cover|Assumptions are unsatisfiable|unknown',text,re.I):
        raise ValueError('Incomplete or vacuous drain query')
    if text.count('Status: PASSED') != 1 or 'Status: FAILED' in text or 'Solver: z3' not in text:
        raise ValueError('Missing successful reachability result')
    if [int(x) for x in re.findall(r'Skipping step (\d+)\.\.',text)] != list(range(18)) or re.findall(r'Checking cover reachability in step (\d+)\.\.',text) != ['18']:
        raise ValueError('Witness query changed its complete reset-to-step18 chain')
    reached = re.findall(r'Reached cover statement in step (\d+) at (.+)',text)
    if len(reached) != 1 or 'reset_reachable_source_witness_10' not in reached[0][1]:
        raise ValueError('Wrong reset-reachable source cover')
    paths = sorted(WITNESS.glob('six-owner-drain-*.vcd'))
    if len(paths) != 1 or row['witness_hashes'] != {rel(p):sha(p) for p in paths}: raise ValueError('Missing or changed solver witness')
    summary = trace_summary(paths[0])
    if summary['cover_step'] != int(reached[0][0]) or row['trace_summary'] != summary:
        raise ValueError('Witness observations differ from the source cover')
    return row


def run():
    frozen.original_preparation()
    WITNESS.mkdir(parents=True,exist_ok=True); BUILD.mkdir(parents=True,exist_ok=True)
    (BUILD/'cover-10.smt2').write_bytes(gzip.decompress((OUT/'cover-10.smt2.gz').read_bytes()))
    toolchain, env = frozen.tools_used(), base.environment()
    if toolchain != frozen.expected_tools(): raise ValueError('Formal toolchain differs from frozen evidence')
    if Path(shutil.which('z3',path=env['PATH']) or '').resolve() != (ROOT/frozen.Z3_BINARY).resolve():
        raise ValueError('Solver resolution differs from its fingerprint')
    for path in WITNESS.glob('six-owner-drain-*.vcd'): path.unlink()
    sources, before, cmd = inputs(), observation(), command(sys.executable)
    log = WITNESS/'six-owner-drain.log'
    print('SOLVE reset-reachable six-owner drain with input-only schedule',flush=True)
    with log.open('w') as output:
        output.write('COMMAND '+json.dumps(cmd)+'\nINPUT '+json.dumps(model_identity(),sort_keys=True)+'\n'); output.flush()
        result = subprocess.run(cmd,cwd=ROOT,env=env,stdout=output,stderr=subprocess.STDOUT,timeout=630)
    paths = sorted(WITNESS.glob('six-owner-drain-*.vcd'))
    row = {'name':NAME,'command':cmd,'exit_code':result.returncode,'before':before,'after':observation(),
           'source_hashes':sources,'tool_hashes':toolchain,'log_sha256':sha(log),
           'witness_hashes':{rel(p):sha(p) for p in paths},
           'trace_summary':trace_summary(paths[0]) if len(paths)==1 else None}
    write(WITNESS/'run.json',row); inspect_witness(row)
    if sources != inputs() or toolchain != frozen.tools_used(): raise ValueError('Inputs/tools changed during query')
    print('PASS six-owner drain source witness at step '+str(row['trace_summary']['cover_step']),flush=True)


def obligations():
    rows = {}
    for item in base.SPECS:
        name = item[0]
        if name == NAME: rows[name] = {'method':'scheduled-existential-cover','queries':['drain']}
        elif name in PARTITIONS: rows[name] = {'method':'partition','queries':frozen.partition_names(PARTITIONS[name])}
        else: rows[name] = {'method':'original','queries':[name]}
    return rows


def certificate_names():
    names = {'arithmetic',*[f'bound-{n}' for n in range(6)]}
    for group in PARTITIONS.values(): names.update(frozen.partition_names(group))
    return sorted(names)


def cells():
    return base.cells() | {'certificate/'+name:1 for name in certificate_names()} | {'certificate/reset-reachable-six-owner-drain':1}


def fixed_fields():
    return {'schema_version':3,'cpu':9,'status':'pass','requirements_closed':['CPU09-G008'],'scope':SCOPE,
            'source_hashes':inputs(),'obligations':obligations(),'cells':cells(),'defined':len(cells()),'unhit':[],
            'tool_hashes':frozen.expected_tools(),
            'tool_versions':{'yosys':'0.71+40 (83320dc12)','smtbmc_source_revision':'83320dc12','yices':'2.6.5','z3':frozen.Z3_VERSION}}


def original_specs():
    return [item for item in base.SPECS if item[0] != NAME and item[0] not in PARTITIONS]


def check(data=None,quiet=False):
    value = read(OUT/'results.json') if data is None else data
    if any(value[key] != item for key,item in fixed_fields().items()):
        raise ValueError('Final formal composition is stale, narrowed or incomplete')
    specs, names = original_specs(), certificate_names()
    if [row['name'] for row in value['original_runs']] != [item[0] for item in specs] or [row['name'] for row in value['runs']] != names:
        raise ValueError('Missing an accepted original proof or exact certificate')
    if value['original_preparation'] != frozen.original_preparation(): raise ValueError('Original source compilation changed')
    for row,item in zip(value['original_runs'],specs): frozen.inspect_original(row,item)
    for row,name in zip(value['runs'],names): frozen.inspect_run(row,name)
    inspect_witness(value['drain'])
    if not quiet:
        print('PASS CPU09-G008: 57 original obligations; 51 original queries, 55 exact certificates, '
              'one reset-reachable six-owner drain witness; safety and fairness scopes unchanged')
    return value


def finish():
    value = fixed_fields() | {'original_preparation':frozen.original_preparation(),
            'original_runs':[read(OUT/(item[0]+'-run.json')) for item in original_specs()],
            'runs':[read(frozen.CERT/(name+'-run.json')) for name in certificate_names()],
            'drain':read(WITNESS/'run.json')}
    check(value); write(OUT/'results.json',value)
    row = copy.deepcopy(next(item for item in read(ROOT/'cores/cpu09/verification/requirements.json')['requirements'] if item['id']=='CPU09-G008'))
    names, path = sorted(value['cells']), rel(OUT/'results.json')
    row.update(status='checked',open=[],inapplicability_reason=None,evidence=[{'kind':'formal','path':path,'detail':SCOPE}],
               interaction_evidence=[{'interaction':text,'path':path,'required_cells':names,'hit_cells':names} for text in row['required_interactions']])
    write(OUT/'proposed-rows.json',[row])


def self_test():
    value = check(quiet=True); tests = 0
    for key,item in [('scope','narrowed'),('source_hashes',{}),('obligations',{}),('cells',{}),('defined',0),('unhit',['missing']),('original_runs',[]),('runs',[])]:
        bad=copy.deepcopy(value);bad[key]=item
        try: check(bad,quiet=True)
        except (ValueError,KeyError,TypeError,IndexError): tests+=1
        else: raise ValueError('Damaged formal composition accepted')
    for key,item in [('name','other'),('command',[]),('exit_code',1),('source_hashes',{}),('tool_hashes',{}),('log_sha256','0'*64),('witness_hashes',{}),('trace_summary',{})]:
        bad=copy.deepcopy(value['drain']);bad[key]=item
        try: inspect_witness(bad)
        except (ValueError,KeyError,TypeError,IndexError): tests+=1
        else: raise ValueError('Damaged drain witness accepted')
    print('PASS CPU09 final formal damaged-record controls='+str(tests))


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action',choices=['run','finish','check','self-test'])
    args=parser.parse_args()
    {'run':run,'finish':finish,'check':check,'self-test':self_test}[args.action]()
