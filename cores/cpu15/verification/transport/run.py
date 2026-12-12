"""Exercise CPU15 transport reuse and warm-epoch exhaustion on the standalone RTL."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import resource
import subprocess

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
FULL_TB = ROOT / 'verification/default-core-integration/full-tag-epoch/cpu15_full_tag_epoch_tb.sv'
LONG_TB = ROOT / 'verification/warm-lifetime/cpu15_lifetime_tb.sv'
CORE = ROOT / 'rtl/cpu15_core.sv'
RECORD = HERE / 'results.json'
CASES = {
    'full': 'CPU15_FULL_TAG_EPOCH_PASS unique=65536 zero_latency=65533 delayed=3 stale=1 recycled=1 warm=1 reset_edges=2',
    'full-hardware': 'CPU15_FULL_TAG_EPOCH_PASS unique=65536 zero_latency=65533 delayed=3 stale=1 recycled=1 warm=1 reset_edges=2',
    'broken-hold': 'CPU15_FULL_TAG_ACK_HOLD',
    'near-max': 'CPU15_LIFETIME_PASS bits=64 cold_reopened=1',
    'broken-wrap': 'CPU15_LIFETIME_NO_WRAP_OR_ACK',
}


def require(condition, why):
    if not condition:
        raise ValueError(why)


def change(text, old, new):
    require(text.count(old) == 1, f'Expected one occurrence of {old}')
    return text.replace(old, new, 1)


def inputs(case):
    rtl = CORE.read_text()
    tb = FULL_TB.read_text()
    top = FULL_TB.stem
    if case == 'broken-hold':
        rtl = change(rtl, '&&!recycle_hold_q&&core_req_valid_i;', '&&core_req_valid_i;')
    if case in ('near-max', 'broken-wrap'):
        # Seed just the cold reset value. The counter, comparator, state machine
        # and datapath retain the production widths. The real default starts at 0.
        rtl = change(rtl, 'warm_resets_o<=0;recycles_o<=0;',
                     "warm_resets_o<=64'hfffffffffffffffe;recycles_o<=0;")
        if case == 'broken-wrap':
            rtl = change(rtl, 'if(warm_resets_o==LAST_EPOCH)begin', "if(1'b0)begin")
        top = LONG_TB.stem
        tb = LONG_TB.read_text()
        tb = change(tb, 'parameter int EPOCH_BITS=2', 'parameter int EPOCH_BITS=64')
        tb = change(tb, "64'(2**EPOCH_BITS-1)", "64'hffffffffffffffff")
        tb = change(tb, 'cpu15_lifetime_guard #', 'cpu15_policy_warm_epoch_guard #')
        tb = change(tb, ',.EPOCH_BITS(EPOCH_BITS),.UNSAFE_WRAP(UNSAFE_WRAP)', '')
        tb = change(tb, 'epoch==0&&!stop', "epoch==LAST-64'd1&&!stop")
        tb = change(tb, 'for(logic[63:0] e=1;e<=LAST;e++)normal_reset(e);', 'normal_reset(LAST);')
        tb = change(tb, 'normal_reset(1);', 'normal_reset(LAST);')
    return rtl, tb, top


def run(case, args):
    dest = ROOT / 'obj_dir' / ('transport-' + case)
    dest.mkdir(parents=True, exist_ok=True)
    rtl, tb, top = inputs(case)
    sources = (ROOT / 'rtl.f').read_text().splitlines()
    if rtl != CORE.read_text():
        (dest / CORE.name).write_text(rtl)
        sources[sources.index('rtl/cpu15_core.sv')] = str(dest / CORE.name)
    bench = FULL_TB
    if top == LONG_TB.stem:
        bench = dest / LONG_TB.name
        bench.write_text(tb)
    cmd = [args.verilator, '--binary', '--timing', '--assert', '-j', str(args.jobs),
           '--top-module', top, '-Wno-TIMESCALEMOD', '-Wno-WIDTHEXPAND',
           '--Mdir', str(dest), '-o', 'sim']
    if case == 'full-hardware':
        cmd.append('-DSYNTHESIS')
    subprocess.run(cmd + sources + [str(bench)], cwd=ROOT, check=True)
    result = subprocess.run([str(dest / 'sim')], cwd=ROOT, timeout=60,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    log = result.stdout.replace(str(ROOT) + '/', '')
    print(log, flush=True)
    return {'exit': result.returncode, 'log': log.splitlines()}


def verify(data):
    paths = [ROOT / p for p in (ROOT / 'rtl.f').read_text().splitlines()]
    paths += [ROOT / 'rtl.f', FULL_TB, LONG_TB, HERE / 'run.py']
    hashes = {p.relative_to(ROOT).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}
    require(data.setdefault('source_sha256', hashes) == hashes, 'Stale transport results')
    require(set(data['cases']) == set(CASES), 'Case inventory')
    for case, signature in CASES.items():
        outcome = data['cases'][case]
        log = outcome['log']
        fatal = [line for line in log if '%Fatal:' in line]
        if case.startswith('broken'):
            require(outcome['exit'] != 0 and len(fatal) == 1 and signature in fatal[0]
                    and not any('_PASS ' in line for line in log), case)
        else:
            require(outcome['exit'] == 0 and not fatal and
                    sum(line.startswith(signature) for line in log) == 1, case)
        if case == 'near-max':
            require('CPU15_LIFETIME_LOCKED last=18446744073709551615 returned=1 stale=1' in log, case)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'validate'))
    parser.add_argument('--jobs', type=int, default=2)
    parser.add_argument('--verilator', default=os.getenv('VERILATOR', 'verilator'))
    args = parser.parse_args()
    if args.action == 'run':
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
        data = {'cases': {case: run(case, args) for case in CASES},
                'simulator': subprocess.check_output([args.verilator, '--version'], text=True).strip()}
        verify(data)
        RECORD.write_text(json.dumps(data, sort_keys=True, indent=2) + '\n')
    recorded = json.loads(RECORD.read_text())
    require('source_sha256' in recorded, 'Missing source digests')
    verify(recorded)
    print('CPU15 standalone transport passed, three positives and two detected mutations')
