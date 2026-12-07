#!/usr/bin/env python3
"""Show that current SV regressions reject isolated copies of the two old bugs.

Official RTL, source manifests, canonical binaries and run records are never
modified. These diagnostics grant no coverage/graduation credit. Their positive
controls are the normal, provenance-checked canonical executions; only a copied
RTL file has its specific repair removed for the counterexample execution.
"""
from pathlib import Path
import hashlib
import json
import shutil
import sys

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / 'tools'))
import advanced
from evidence import validate_run


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    manifest = advanced.read_manifest(11)
    folder = ROOT / 'build/cpu11/pre-fix-regressions'
    folder.mkdir(parents=True, exist_ok=True)
    cases = [
        ('faulted-reader', 'memory-matrix', 'cores/cpu11/rtl/cpu11_lsq.sv',
         [('!q[ld].store&&!q[ld].fault&&live_i[ld].valid', '!q[ld].store&&live_i[ld].valid', 2)],
         'CPU11_LSQ_OVERLAP'),
        ('mmu-flush-response', 'service-matrix', 'cores/cpu11/rtl/cpu11_service.sv',
         [('(mmu_response_ready&&!mmu_flush)||bus_state_q==BUS_WAIT', 'mmu_response_ready||bus_state_q==BUS_WAIT', 1),
          ('.mem_valid_i(rsp_valid_i&&!mmu_flush)', '.mem_valid_i(rsp_valid_i)', 1)],
         'CPU12_SERVICE_SATP_SAME_EDGE_GUARD'),
    ]
    records = []
    tool = str(ROOT / '.tools/python/verilator/bin/verilator')
    for name, tier, source, changes, fatal in cases:
        config = manifest['tiers'][tier]
        control_name = f'{tier}-seed-1'
        control_binary = advanced.binary_path(11, tier, config)
        control_log = ROOT / f'build/cpu11/results/{control_name}.log'
        control = validate_run(control_log, binary=control_binary)
        if control['result'] != 'pass':
            raise RuntimeError(f'{control_name}: canonical positive is required first')
        run = next(r for r in manifest['runs'] if r['name'] == control_name)
        advanced.validate_log(manifest, run, control_log.read_text())
        original = ROOT / source
        repaired_text = original.read_text()
        old_text = repaired_text
        for fixed, old, expected in changes:
            if old_text.count(fixed) != expected:
                raise RuntimeError(f'{name}: repair shape changed; review counterexample transformation')
            old_text = old_text.replace(fixed, old)
        work = folder / name
        work.mkdir(parents=True, exist_ok=True)
        copy = work / original.name
        copy.write_text(old_text)
        mdir = work / 'generated'
        mdir.mkdir(parents=True, exist_ok=True)
        binary = mdir / 'counterexample'
        sources = [advanced.relative(copy) if s == source else s for s in config['sources']]
        command = [tool, *advanced.generation_options(11), '--timing', '--assert', '-j', '1',
                   '-Wall', '-Wno-UNUSEDSIGNAL', '-Wno-UNUSEDPARAM', '-Wno-PINCONNECTEMPTY',
                   *sources, '--top-module', config['top'], '--Mdir', advanced.relative(mdir), '-o', binary.name]
        print(f'BUILD isolated pre-fix {name}', flush=True)
        if advanced.execute(command, work/'generation.log', 3600):
            raise RuntimeError(advanced.tail(work/'generation.log'))
        link = advanced.staged_link_command(mdir, config['top'], 1)
        if advanced.execute(link, work/'link.log', 7200):
            raise RuntimeError(advanced.tail(work/'link.log'))
        execution = [str(binary), *run.get('args', [])]
        log = work / 'counterexample.log'
        status = advanced.execute(execution, log, 600)
        # Use the ordinary standalone exact-fatal parser. Timeouts, unrelated
        # assertions, crashes without this one fatal, and a passing old RTL
        # are not accepted as the expected regression counterexample.
        negative = dict(run, name=name, standalone_fatal=fatal)
        observed = advanced.validate_log(manifest, negative, log.read_text(), status)
        if original.read_text() != repaired_text:
            raise RuntimeError('official repaired source changed during isolated experiment')
        records.append({'name': name, 'status': 'expected_counterexample',
                        'control_run': control_name, 'control_log_sha256': sha(control_log),
                        'fixed_source': source, 'fixed_source_sha256': sha(original),
                        'old_source_copy': advanced.relative(copy), 'old_source_sha256': sha(copy),
                        'transformations': [{'fixed': f, 'old': o, 'occurrences': n} for f,o,n in changes],
                        'generation_command': command, 'link_command': link, 'execution_command': execution,
                        'exit_status': status, 'observations': observed,
                        'log': advanced.relative(log), 'log_sha256': sha(log)})
        print(f'PASS isolated pre-fix {name}: {fatal}', flush=True)
        shutil.rmtree(mdir)
    output = {'schema_version': 1, 'scope': 'Isolated pre-fix diagnostics; no positive coverage credit',
              'checker_sha256': sha(Path(__file__)), 'experiments': records}
    destination = ROOT / 'build/cpu11/pre-fix-regressions.json'
    destination.write_text(json.dumps(output, indent=2)+'\n')
    print(f'PASS both restored RTL repairs have executable pre-fix counterexamples: {destination.relative_to(ROOT)}')


if __name__ == '__main__':
    main()
