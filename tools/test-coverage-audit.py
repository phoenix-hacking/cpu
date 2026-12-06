#!/usr/bin/env python3
"""Adversarial checks for the graduation gate, using disposable fixtures."""
import importlib.util
import json
from pathlib import Path
import tempfile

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
print(f"PASS requirement gate: {checks} adversarial schema/evidence cases")
