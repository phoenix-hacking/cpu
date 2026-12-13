#!/usr/bin/env python3
"""Validate curriculum metadata and local documentation links; no CPU model."""
import json
from pathlib import Path
import re
import sys

root = Path(__file__).resolve().parent.parent
errors = []
course = json.loads((root / "curriculum/cpus.json").read_text())
suite = json.loads((root / "verification/suite-index.json").read_text())
records = course["cpus"]
expected = [f"cpu{i:02d}" for i in range(1, 29)]
if [r["id"] for r in records] != expected:
    errors.append("CPU manifest must contain CPU01 through CPU28 exactly once in order")
if [r["cpu"] for r in suite["suites"]] != expected:
    errors.append("Suite manifest must contain CPU01 through CPU28 exactly once in order")
suite_by_cpu = {r["cpu"]: r for r in suite["suites"]}
scenarios = 0
for r in records:
    owner = Path("cores") / r["id"]
    if r.get("source_directory") != owner.as_posix():
        errors.append(f"{r['id']}: source_directory must name its own CPU folder")
    for field in ("lesson", "verification_plan"):
        if not (root / r[field]).is_file():
            errors.append(f"{r['id']}: missing {field}")
        if not Path(r[field]).is_relative_to(owner):
            errors.append(f"{r['id']}: {field} must stay inside its own CPU folder")
    if r["rtl_status"] == "implemented":
        if "rtl_top_source" in r:
            # A system stage can retain the prior local processor unchanged.
            # Validate the named system top and its membership in rtl.f.
            rtl_source = Path(r["rtl_top_source"])
            rtl_top = r["rtl_top"]
            if (not rtl_source.is_relative_to(owner / "rtl") or ".." in rtl_source.parts or
                    not (root / rtl_source).is_file() or
                    str(rtl_source.relative_to(owner)) not in (root / owner / "rtl.f").read_text().splitlines() or
                    not re.fullmatch(r"[A-Za-z_][A-Za-z_0-9]*", rtl_top) or
                    not re.search(r"\bmodule\s+" + re.escape(rtl_top) + r"\b", (root / rtl_source).read_text())):
                errors.append(f"{r['id']}: invalid local RTL system top")
        elif not (root / owner / f"rtl/{r['id']}_core.sv").is_file():
            errors.append(f"{r['id']}: missing local core implementation")
        for relative in (f"tb/{r['id']}_tb.sv", "Makefile"):
            if not (root / owner / relative).is_file():
                errors.append(f"{r['id']}: missing CPU-local implementation file {relative}")
        # A stage may retain an earlier top while qualifying a named later
        # implementation. Validate its actual declared UVM module, rather than
        # requiring an unused convention-named wrapper to satisfy metadata.
        uvm_source = Path(r.get("uvm_top_source", str(owner / f"verification/uvm/{r['id']}_uvm_top.sv")))
        uvm_top = r.get("uvm_simulation_top", r['id'] + '_uvm_top')
        if not uvm_source.is_relative_to(owner) or not (root / uvm_source).is_file():
            errors.append(f"{r['id']}: UVM top source must exist inside its own CPU folder")
        elif not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", uvm_top) or not re.search(
                r"\bmodule\s+" + re.escape(uvm_top) + r"\b", (root / uvm_source).read_text()):
            errors.append(f"{r['id']}: declared UVM module is absent from its source")
        for field in ("implementation_contract", "execution_evidence", "validation_report"):
            path = r.get(field, "")
            if not path or not Path(path).is_relative_to(owner) or not (root / path).is_file():
                errors.append(f"{r['id']}: {field} must exist inside its own CPU folder")
    elif r["rtl_status"] == "in_progress":
        # A partial implementation has executable evidence for its named wave,
        # while the original full-stage and UVM obligations remain visible.
        if r.get("executable_suite_status") != "partial" or r.get("graduation_status") != "open":
            errors.append(f"{r['id']}: an in-progress stage needs a partial suite and open graduation")
        for relative in (f"rtl/{r['id']}_core.sv", f"tb/{r['id']}_tb.sv", "Makefile"):
            if not (root / owner / relative).is_file():
                errors.append(f"{r['id']}: missing partial implementation file {relative}")
        for field in ("implementation_contract", "execution_evidence", "validation_report", "wave_plan"):
            path = r.get(field, "")
            if not path or not Path(path).is_relative_to(owner) or not (root / path).is_file():
                errors.append(f"{r['id']}: partial {field} must exist inside its CPU folder")
        waves = r.get("completed_waves", [])
        count = r.get("implementation_waves", 0)
        if (type(count) is not int or count < 2 or not isinstance(waves, list) or not waves
                or any(type(w) is not int for w in waves) or waves != list(range(1, len(waves) + 1))
                or len(waves) >= count):
            errors.append(f"{r['id']}: completed waves must be a nonempty proper prefix of the wave plan")
        evidence_path = root / r.get("execution_evidence", "")
        if evidence_path.is_file():
            evidence = json.loads(evidence_path.read_text())
            if (evidence.get("cpu") != int(r['id'][3:]) or evidence.get("status") != "pass"
                    or evidence.get("wave") != (waves[-1] if waves else None)
                    or evidence.get("stage_graduation") != "open"
                    or evidence.get("verification_closure") != "not_claimed"):
                errors.append(f"{r['id']}: partial execution evidence does not match its completed wave")
    plan = root / r["verification_plan"]
    if not plan.is_file():
        continue
    ids = re.findall(r"^\| (CPU\d{2}-V\d{3}) \|", plan.read_text(), re.M)
    prefix = r["id"].upper() + "-V"
    if len(ids) < 12 or len(ids) != len(set(ids)) or any(not i.startswith(prefix) for i in ids):
        errors.append(f"{r['id']}: requires at least 12 distinct correctly prefixed scenario rows")
    if ids != suite_by_cpu.get(r["id"], {}).get("scenario_ids"):
        errors.append(f"{r['id']}: scenario IDs differ from suite manifest")
    if r["rtl_status"] not in ("implemented", "in_progress", "not_implemented"):
        errors.append(f"{r['id']}: unknown RTL implementation status")
    if r["rtl_status"] == "not_implemented" and r["executable_suite_status"] != "specified_only":
        errors.append(f"{r['id']}: an absent DUT cannot have an executable suite claim")
    if r["verification_closure"] != "not_claimed":
        errors.append(f"{r['id']}: closure needs a new reviewed evidence policy")
    scenarios += len(ids)

# Keep CPU-specific files beside their lesson. Generic helpers can be shared,
# while a later CPU may explicitly depend on an earlier CPU's implementation.
for pattern in ("rtl/cpu*.sv", "tb/cpu*.sv", "verification/uvm/cpu*.sv",
                "verification/cpu*-contract.md", "verification/evidence/cpu*.json"):
    for misplaced in root.glob(pattern):
        errors.append(f"CPU-specific asset is outside its CPU folder: {misplaced.relative_to(root)}")

for folder in (root, root / "docs", root / "cores", root / "verification", root / "curriculum"):
    files = folder.glob("*.md") if folder == root else folder.rglob("*.md")
    for path in files:
        for target in re.findall(r"\]\(([^\s)]+)\)", path.read_text()):
            if re.match(r"[a-zA-Z][a-zA-Z0-9+.-]*:", target) or target.startswith("#"):
                continue
            relative = target.split("#", 1)[0]
            if relative and not (path.parent / relative).exists():
                errors.append(f"{path.relative_to(root)}: missing local link {target}")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print(f"Curriculum metadata and links: 28 CPUs, {scenarios} named verification scenarios")
