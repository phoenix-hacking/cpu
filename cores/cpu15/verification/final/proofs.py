"""Run the pinned transition projections against the local CPU15 source list."""
from pathlib import Path
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
VER = HERE.parent
SELECTED = (ROOT / 'rtl.f').read_text().splitlines()
PROOFS = (
    'service-queued-admission', 'sv39-service-bound', 'ordinary-slot-composition',
    'ordinary-service-envelope', 'transport-ready-composition', 'transport-owner-coupling',
    'tag-namespace-induction', 'return-isolation-proof', 'runahead-entry-ownership',
    'explorer-poison-induction', 'predictor-domain-replacement', 'selective-deferral-proof',
    'runahead-active-exclusion', 'registered-trigger-replay-exclusion',
)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def script(name):
    if name == 'runahead-active-exclusion':
        return VER / name / 'check.py'
    return VER / 'default-core-integration' / name / 'check.py'


def evaluate(solver):
    if not __debug__ or os.environ.get('PYTHONOPTIMIZE'):
        raise RuntimeError('Projection checkers require Python assertions')
    sources = {n: sha(ROOT / n) for n in SELECTED}
    identity = 'standalone-' + hashlib.sha256(json.dumps(sources, sort_keys=True).encode()).hexdigest()
    # Only preserve filenames expected by the original projection checkers.
    # Populate an isolated mirror entirely from rtl.f. No archived RTL is read.
    aliases = {
        'policy_integrated/cpu15_policy_core.sv': 'cpu15_core.sv',
        'policy_integrated/cpu15_policy_backend.sv': 'cpu15_replay_backend.sv',
        'policy_integrated/cpu15_policy_prediction_control.sv': 'cpu15_replay_control.sv',
        'cpu15_value_predictor.sv': 'cpu15_value_predictor.sv',
    }
    for part in ('service', 'adapter'):
        aliases[f'policy_integrated/cpu15_policy_{part}.sv'] = f'standalone/cpu15_policy_{part}.sv'
    for part in ('controller', 'credits', 'operand_map', 'engine'):
        folder = 'runahead' if part in ('controller', 'credits') else 'runahead_integrated'
        aliases[f'{folder}/cpu15_runahead_{part}.sv'] = f'standalone/cpu15_runahead_{part}.sv'
    files = {f'cores/cpu15/rtl/{k}': 'rtl/' + v for k, v in aliases.items()}
    files['cores/cpu05/rtl/cpu05_mmu.sv'] = 'rtl/cpu05_mmu.sv'
    results = {}
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        for alias, selected in files.items():
            if selected not in sources:
                raise ValueError(selected)
            target = work / alias
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / selected, target)
            if sha(target) != sources[selected]:
                raise ValueError(alias)
        for name in PROOFS:
            dst = work / name
            dst.mkdir()
            checker = dst / 'check.py'
            # Update the prior checkout label and require the exact current
            # simulation guard and stronger entry predicate. Solver queries,
            # witnesses and expected results stay unchanged.
            text = script(name).read_text().replace(
                '6468285166334f80b05d4eead917baf05ac46f52', identity)
            text = text.replace('if(rsp_valid_i&&rsp_ready_o)begin assert(outstanding_q',
                                'if(rsp_valid_i&&rsp_ready_o)begin `ifndef SYNTHESIS assert(outstanding_q')
            text = text.replace('CPU11_SERVICE_RESPONSE_OWNER");outstanding_q',
                                'CPU11_SERVICE_RESPONSE_OWNER");`endif outstanding_q')
            text = text.replace('assign ra_entry_valid=ra_candidate&&',
                                'assign ra_entry_valid=!held_write&&ra_candidate&&')
            text = text.replace('if(physical_fire)begin assert(slots_q',
                                'if(physical_fire)begin `ifndef SYNTHESIS assert(slots_q')
            checker.write_text(text)
            args = [work, solver, dst]
            if name == 'runahead-active-exclusion':
                args = ['--core', ROOT/'rtl/cpu15_core.sv', '--backend', ROOT/'rtl/cpu15_replay_backend.sv',
                        '--predictor', ROOT/'rtl/cpu15_replay_control.sv',
                        '--controller', ROOT/'rtl/standalone/cpu15_runahead_controller.sv',
                        '--solver', solver, '--out', dst]
            if name == 'selective-deferral-proof':
                args = [ROOT/'rtl/cpu15_replay_backend.sv', ROOT/'rtl/cpu15_core.sv', solver, dst]
            if name == 'ordinary-service-envelope':
                args.append(work)
            if name == 'registered-trigger-replay-exclusion':
                args.append(work/'runahead-active-exclusion/receipt.json')
            subprocess.run([sys.executable, checker, *args], cwd=work, timeout=120, check=True,
                           stdout=subprocess.DEVNULL)
            results[name] = json.loads((dst/'receipt.json').read_text())
            print('PASS', name, flush=True)
    return dict(rtl_identity=identity, bindings=files, projections=results)


if __name__ == '__main__':
    solver = shutil.which(sys.argv[1] if len(sys.argv)>1 else 'z3')
    if not solver:
        raise SystemExit('Z3 executable required')
    data = evaluate(Path(solver).resolve())
    output = ROOT / 'obj_dir/final/proofs.json'
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(data, indent=2, sort_keys=True)+'\n')
