"""CPU15 Wave 3. Rebuild individual profiles or audit the published evidence."""
import argparse
import hashlib
import json
import lzma
import os
import resource
import shutil
import subprocess
import sys
from pathlib import Path

import access
import negatives
import priority
import proofs
from audit import summarize

ROOT = Path(__file__).resolve().parents[2]
HERE = Path('verification/final')
OUT = Path('obj_dir/final')
PACK = HERE/'observations.json.xz'
REPORT = HERE/'coverage.json'
WIDE_LIST = {'adapter_pressure', 'explorer_completion', 'policy_consumers', 'policy_probes', 'policy_trigger'}
INHERITED = {'context', 'policy_inherited'}
PROFILES = {
    'policy_consumers': '4 6', 'policy_probes': '4 6', 'policy_trigger': '4 6',
    'policy_trigger_irq': '4 6', 'confidence': '4 6 e1t1 e1t2 e1t3 e4t1 e4t2 e4t3 e16t1 e16t3', 'policy_control': '4 6',
    'reset_matrix': 'w4 w6', 'adapter_pressure': '1 2 4', 'explorer_completion': 'all',
    'squash_training_four': '4', 'older_store_fence': '4c0 4c1 6c0 6c1', 'older_store_younger_load': '6',
    'prediction_access_fault': '6', 'temp_byte_integrated': '6', 'retained_trigger_prediction': '6',
    'minimum_tag': '1 2 4', 'active_tag_recycle': '4 6', 'warm_certified_recycle': '4 6',
    'context': 'standalone', 'policy_inherited': '6',
}
BUILDS = [f'{n}-{i}' for n, ids in PROFILES.items() for i in ids.split()]


def sources(profile):
    name = profile.split('-')[0]
    tb = (HERE if name != 'explorer_completion' else Path('verification/explorer-completion'))/f'cpu15_{name}_tb.sv'
    files = (HERE/'core.f').read_text().splitlines()
    if [f for f in files if f.startswith('rtl/')] != Path('rtl.f').read_text().splitlines() + [
            'rtl/cpu06_pkg.sv', 'rtl/cpu06_l1.sv', 'rtl/cpu06_fabric.sv']:
        raise ValueError('Wave 3 must use the current standalone RTL in compile order')
    if name not in WIDE_LIST:
        text = tb.read_text()
        files = [f for f in files if f.startswith('rtl/') or 'serial_fabric_model' in f]
        for key, extras in (
            ('cpu05_ref_pkg', ['tb/cpu05_ref_pkg.sv']),
            ('cpu15_policy_ref_pkg', ['verification/policy-completion/cpu15_policy_ref_pkg.sv']),
            ('cpu15_policy_cov_pkg', ['verification/policy-completion/cpu15_policy_cov_pkg.sv']),
            ('cpu15_wave3_ref_pkg', ['verification/wave3/cpu15_wave3_ref_pkg.sv',
                                     'verification/wave3/cpu15_runahead_memory_model.sv']),
            ('cpu15_trigger_cov_pkg', ['verification/trigger-completion/cpu15_trigger_cov_pkg.sv']),
            ('cpu15_policy_recovery_cov_pkg', ['verification/policy-recovery/cpu15_policy_recovery_cov_pkg.sv']),
        ):
            if key in text:
                files.extend(extras)
    if name == 'context':
        files += [str(HERE/'cpu05_program_pkg.sv'), 'verification/harts/cpu15_hart.sv']
    if name == 'policy_inherited':
        files.append(str(HERE/'cpu14_qualification_fabric_monitor.sv'))
    return files+[str(tb)]


def hashes():
    files = {Path(f) for p in BUILDS for f in sources(p)}
    files.update({Path('rtl.f'), HERE/'core.f', HERE/'faults.json', HERE/'cpu15_priority_tb.sv', HERE/'cpu15_access_tb.sv',
                  Path('verification/standalone-results.json'),Path('verification/ablation/results.json'),
                  Path('verification/ablation/traces.zip'),
                  HERE/'cpu14_qualification_reset_campaign.svh'})
    files.update(HERE.glob('*.py'))
    files.update(proofs.script(n).relative_to(ROOT) for n in proofs.PROOFS)
    return {'cores/cpu15/'+str(f): proofs.sha(f) for f in sorted(files)}


def runs(profile):
    return ('1', '42', 'reset1', 'reset42') if profile == 'policy_inherited-6' else ('1', '42')


def build(profile, jobs):
    name, ident = profile.split('-')
    work = OUT/profile
    work.mkdir(parents=True, exist_ok=True)
    files = sources(profile)
    (work/'list.f').write_text('\n'.join(files)+'\n')
    params = [] if name in INHERITED else ['-GWIDTH='+ident.lstrip('w')]
    if name == 'confidence' and ident.startswith('e'):
        entries, threshold = ident[1:].split('t')
        params = ['-GWIDTH=6', '-GPRED_ENTRIES='+entries, '-GPRED_THRESHOLD='+threshold]
    if name == 'older_store_fence':
        width, changed = ident.split('c')
        params = ['-GWIDTH='+width, "-GCHANGE=1'b"+changed]
    if name == 'minimum_tag':
        params = ['-GLIMIT='+ident]
    if name == 'adapter_pressure':
        params = ['-GEXP_SLOTS='+ident]
    if name == 'explorer_completion':
        params = ['--coverage-max-bins', '20000']
    opt = '-O1' if name in INHERITED else '-O0'
    args = ['verilator','--binary','--timing','--assert','--unroll-count','4','--coverage-user',
            '-Wall','-Wno-PINCONNECTEMPTY','-Wno-PINMISSING','-Wno-UNUSEDPARAM','-Wno-UNUSEDSIGNAL',
            '--output-split-cfuncs','500','--output-groups','48' if name in WIDE_LIST else '12',
            '--output-groups-size','8388608','-j',str(jobs),'-MAKEFLAGS',f'OPT_FAST={opt} OPT_SLOW=-O0',
            '--top-module',Path(files[-1]).stem,*params,'--Mdir',work,'-o','sim','-f',work/'list.f']
    print('Building', profile, flush=True)
    with (work/'build.log').open('w') as out:
        subprocess.run(args, stdout=out, stderr=subprocess.STDOUT, check=True, timeout=1500)
    for key in runs(profile):
        base = work/key
        extras = ['+RESET_CAMPAIGN'] if key.startswith('reset') else []
        if name not in WIDE_LIST | INHERITED:
            extras.append(f'+TRACE_FILE={base}.trace')
        with base.with_suffix('.log').open('w') as out:
            subprocess.run([work/'sim', '+SEED='+key.removeprefix('reset'), *extras,
                            f'+verilator+coverage+file+{base}.dat'], stdout=out, stderr=subprocess.STDOUT,
                           check=True, timeout=2400)
    if name == 'policy_inherited':
        with (work/'reject.log').open('w') as out:
            rc = subprocess.run([work/'sim','+SEED=1','+MUTATE_ARCH=1'], stdout=out,
                                stderr=subprocess.STDOUT, timeout=180).returncode
        (work/'rc').write_text(str(rc))
    # Keep binaries and raw outputs. Full-core C++ intermediates are large.
    for path in work.glob('Vcpu15_*'):
        if path.is_file():
            path.unlink()


def collect():
    files = ['proofs.json', 'policy_inherited-6/reject.log', 'policy_inherited-6/rc']
    for p in BUILDS:
        if (OUT/p/'list.f').read_text().splitlines() != sources(p):
            raise ValueError('compile list mismatch '+p)
        for key in runs(p):
            files.extend(f'{p}/{key}.{suffix}' for suffix in ('dat','log'))
            if p.split('-')[0] in ('temp_byte_integrated','retained_trigger_prediction'):
                files.append(f'{p}/{key}.trace')
    for sub in ('access', 'drop_domain'):
        files += [f'{sub}/{f}' for f in ('run.log','rc','access.svh')]
    for sub in ('priority', 'reverse_age'):
        files += [f'{sub}/{f}' for f in ('run.log','rc','recovery.svh')]
    for n in negatives.FAULTS['mutants']:
        files += [f'negative/{n}/{f}' for f in ('reject.log','returncode')]
    return {f:(OUT/f).read_text() for f in files}


def audit(raw):
    for p in BUILDS:
        for key in runs(p):
            if f'{p}/{key}.log' not in raw or f'{p}/{key}.dat' not in raw:
                raise ValueError(f'missing run {p}/{key}')
    result = summarize(raw, BUILDS, runs)
    result['source_hashes'] = hashes()
    return result


def validate():
    raw = json.loads(lzma.decompress(PACK.read_bytes()))
    result = audit(raw)
    result['observations_sha256'] = proofs.sha(PACK)
    if result != json.loads(REPORT.read_text()):
        raise ValueError('evidence or source changed, regenerate Wave 3')
    print(f"CPU15 Wave 3 evidence PASS, {len(result['runs'])} runs, "
          f"{len(result['negatives'])} negatives, {len(result['projections'])} projections")
    return raw


def main():
    os.chdir(ROOT)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command',choices=['run','validate','collect','build','proofs','negatives','priority','access'])
    parser.add_argument('profiles',nargs='*')
    parser.add_argument('--jobs',type=int,default=2)
    parser.add_argument('--verilator',default='verilator')
    args = parser.parse_args()
    if args.command == 'validate':
        validate()
        return
    if args.profiles and (args.command!='build' or set(args.profiles)-set(BUILDS)):
        parser.error('use build with names from '+', '.join(BUILDS))
    resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    if args.command not in ('proofs','collect'):
        tool = shutil.which(args.verilator)
        if not tool:
            raise SystemExit('Verilator 5.054 required')
        os.environ['PATH'] = str(Path(tool).absolute().parent)+os.pathsep+os.environ['PATH']
        if 'Verilator 5.054 ' not in subprocess.check_output(['verilator','--version'],text=True):
            raise SystemExit('expected Verilator 5.054')
    if args.command in ('run','build'):
        for p in args.profiles or BUILDS:
            build(p,args.jobs)
    if args.command in ('run','access'):
        access.run(False)
        access.run(True)
    if args.command in ('run','priority'):
        priority.run(False)
        priority.run(True)
    if args.command in ('run','negatives'):
        for n in negatives.FAULTS['mutants']:
            negatives.run(n)
    if args.command in ('run','proofs'):
        subprocess.run([sys.executable,HERE/'proofs.py'],check=True)
    if args.command in ('run','collect'):
        raw = collect()
        result = audit(raw)
        PACK.write_bytes(lzma.compress(json.dumps(raw,sort_keys=True).encode()))
        result['observations_sha256'] = proofs.sha(PACK)
        REPORT.write_text(json.dumps(result,sort_keys=True,indent=2)+'\n')
        validate()


if __name__ == '__main__':
    main()
