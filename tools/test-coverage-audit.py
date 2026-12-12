#!/usr/bin/env python3
"""Adversarial checks for the graduation gate, using disposable fixtures."""
import importlib.util
import json
from pathlib import Path
import tempfile
from unittest.mock import patch

import evidence
import cpu13_evidence

spec = importlib.util.spec_from_file_location("coverage_audit", Path(__file__).with_name("coverage-audit.py"))
audit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audit)
checks = 0
with tempfile.TemporaryDirectory(prefix="cpu-requirement-gate-") as directory:
    audit.ROOT = Path(directory)
    root = audit.ROOT / "cores/cpu01"
    (root / "verification").mkdir(parents=True)
    (root / "verification.md").write_text("| CPU01-V001 | operation | oracle | interaction |\n")
    row = {"id": "CPU01-V001", "title": "operation", "status": "open", "evidence": [],
           "required_interactions": ["interaction"], "open": ["not executed"], "inapplicability_reason": None}
    def evaluate(value, expected):
        global checks
        (root / "verification/requirements.json").write_text(json.dumps({"schema_version": 1, "cpu": 1, "requirements": value}))
        try:
            audit.audit(1, True)
            accepted = True
        except audit.EvidenceError:
            accepted = False
        assert accepted == expected, (value, expected)
        checks += 1
    evaluate([row], True)
    evaluate([], False)
    evaluate([row, row], False)
    evaluate([dict(row, status="checked", open=[])], False)
    source = {"kind": "source", "path": "cores/cpu01/verification.md", "detail": "documentation only"}
    evaluate([dict(row, status="checked", open=[], evidence=[source])], False)
    evaluate([dict(row, status="checked", open=[], evidence=[source], documentary=True)], False)
    evaluate([dict(row, status="not_applicable", open=[], inapplicability_reason="unreachable", evidence=[source])], False)
    evaluate([dict(row, evidence=[dict(source, path="../../outside")])], False)
    evaluate([dict(row, status="open", open=[])], False)
    doc = {"id": "CPU01-G001", "title": "Written contract", "status": "checked", "evidence": [source],
           "documentary": True, "required_interactions": [], "open": [], "inapplicability_reason": None}
    evaluate([row, doc], True)

# Exercise both public consumers with the real provenance implementations.
# Disposable metadata fixtures make no claim that a CPU/compiler was executed.
# CPU1 and CPU12 cover the two legacy source inventories; CPU13 has its own
# producer identity and must not be sent to the legacy validator.
with tempfile.TemporaryDirectory(prefix="cpu-audit-dispatch-") as directory:
    fixture = Path(directory)
    with patch.object(audit, 'ROOT', fixture), patch.object(evidence, 'ROOT', fixture), \
            patch.object(cpu13_evidence, 'ROOT', fixture):
        tool = fixture/'version-tool'
        tool.write_text("#!/bin/sh\nprintf 'provenance-fixture-tool\\n'\n")
        tool.chmod(0o700)
        runner = fixture/'fixture-runner.py'
        runner.write_text('# Disposable provenance fixture; never executed.\n')
        for cpu in (1, 12, 13):
            producer = cpu13_evidence if cpu == 13 else evidence
            if cpu >= 5:
                manifest = fixture/f'cores/cpu{cpu:02d}/verification/sources.json'
                manifest.parent.mkdir(parents=True, exist_ok=True)
                manifest.write_text(json.dumps({'tiers': {'fast': {
                    'sources': [f'cores/cpu{cpu:02d}/rtl/fixture.sv']}}}))
            else:
                manifest = fixture / f'cores/cpu{cpu:02d}/fast.f'
                manifest.parent.mkdir(parents=True, exist_ok=True)
                manifest.write_text('rtl/fixture.sv\n')
            sources = producer._sources(cpu, 'fast')
            for source in sources:
                source.parent.mkdir(parents=True, exist_ok=True)
                if not source.exists():
                    source.write_text('// Disposable source identity fixture.\n')
            build_dir = fixture/('build' if cpu == 1 else f'build/cpu{cpu:02d}')
            binary = build_dir/'fast/fixture-binary'
            binary.parent.mkdir(parents=True, exist_ok=True)
            binary.write_bytes(b'disposable binary identity fixture\n')
            producer.begin_build(cpu, 'fast', binary, str(tool))
            build = producer.finish_build(binary)
            log = build_dir/'results/fixture.log'
            log.parent.mkdir(parents=True, exist_ok=True)
            log.write_text('Disposable run identity fixture.\n')
            producer.record_run(binary, log, None, [runner], 'pass', [str(binary)])
            summary = {'functional_coverage': {'ordinary': {'defined': 1, 'hit': 1, 'unhit': []},
                       'illegal': {'hit': 0}}, 'source_hashes': build['inputs']['source_hashes'],
                       'runs': [{'log': log.relative_to(fixture).as_posix()}]}
            (log.parent/'summary.json').write_text(json.dumps(summary))
            checked = {'id': f'CPU{cpu:02d}-V001', 'open': [], 'required_interactions': [],
                       'evidence': [{'kind': 'run', 'path': str(log.relative_to(fixture))+'.run.json'}]}
            audit.check_bin_closure(cpu)
            audit.validate_checked(checked, cpu)
            checks += 2
            if cpu == 13:
                # Routing must retain the original stale-evidence checks and
                # the audit's common EvidenceError interface.
                original = log.read_bytes()
                log.write_bytes(original+b'changed\n')
                try:
                    audit.check_bin_closure(cpu)
                except audit.EvidenceError:
                    checks += 1
                else:
                    raise AssertionError('CPU13 audit accepted a changed run log')
                log.write_bytes(original)
                sources[0].write_text('// changed after provenance capture\n')
                try:
                    audit.validate_checked(checked, cpu)
                except audit.EvidenceError:
                    checks += 1
                else:
                    raise AssertionError('CPU13 audit accepted a changed source')
print(f"PASS requirement gate: {checks} adversarial schema/evidence cases")
