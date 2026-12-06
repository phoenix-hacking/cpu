#!/usr/bin/env python3
"""Bind build and run evidence to current inputs; never adopt an unstamped build.

Paths in JSON are repository-relative when possible. Sidecars append their
suffix: binary.inputs.json, binary.build.json, and result.log.run.json.
This is reproducibility bookkeeping, not a cryptographic attestation that a
compiler or a trusted runner executed the commands it was given.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from typing import Any


ROOT = Path(__file__).resolve().parents[1]
THIS_FILE = Path(__file__).resolve()
SCHEMA_VERSION = 1


class EvidenceError(ValueError):
    """Missing, inconsistent, or stale evidence."""


def _absolute(path: str | Path) -> Path:
    # Keep a repository-local symlink spelled locally for portable metadata.
    return Path(os.path.abspath(Path(path).expanduser()))


def _stored_path(path: str | Path) -> str:
    absolute = _absolute(path)
    try:
        return absolute.relative_to(ROOT).as_posix()
    except ValueError:
        return str(absolute)


def _load_path(path: str) -> Path:
    if not isinstance(path, str) or not path:
        raise EvidenceError("invalid path in provenance metadata")
    value = Path(path)
    return _absolute(value if value.is_absolute() else ROOT / value)


def _sidecar(path: Path, suffix: str) -> Path:
    return Path(str(path) + suffix)


def _sha256(path: Path, *, nonempty: bool = False) -> str:
    try:
        before = path.stat()
        if not path.is_file() or (nonempty and before.st_size == 0):
            raise EvidenceError(f"missing or empty evidence file: {_stored_path(path)}")
        digest = hashlib.sha256()
        with path.open("rb") as stream:
            for block in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(block)
        after = path.stat()
    except OSError as exc:
        raise EvidenceError(f"cannot read {_stored_path(path)}: {exc.strerror}") from exc
    if (before.st_size, before.st_mtime_ns, before.st_ino) != (
        after.st_size, after.st_mtime_ns, after.st_ino
    ):
        raise EvidenceError(f"file changed while hashing: {_stored_path(path)}")
    return digest.hexdigest()


def _fingerprint(value: Any) -> str:
    return hashlib.sha256(
        json.dumps(value, sort_keys=True, separators=(",", ":")).encode("utf-8")
    ).hexdigest()


def _now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def _write_json(path: Path, value: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary: str | None = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w", encoding="utf-8", dir=path.parent, prefix=path.name + ".", delete=False
        ) as stream:
            temporary = stream.name
            json.dump(value, stream, sort_keys=True, indent=2)
            stream.write("\n")
        os.replace(temporary, path)
    finally:
        if temporary is not None:
            Path(temporary).unlink(missing_ok=True)


def _document(path: Path, kind: str) -> dict[str, Any]:
    try:
        with path.open(encoding="utf-8") as stream:
            value = json.load(stream)
    except (OSError, ValueError) as exc:
        raise EvidenceError(f"missing or invalid provenance {_stored_path(path)}: {exc}") from exc
    if not isinstance(value, dict) or value.get("schema_version") != SCHEMA_VERSION or value.get("kind") != kind:
        raise EvidenceError(f"unsupported {kind} provenance: {_stored_path(path)}")
    return value


def _sources(cpu: int, tier: str) -> list[Path]:
    if cpu in (5, 6, 7, 8, 9, 10, 11, 12):
        manifest = ROOT / f"cores/cpu{cpu:02d}/verification/sources.json"
        try:
            document = json.loads(manifest.read_text())
            selected = document["tiers"][tier]
            files = [ROOT / name for name in selected["sources"]]
            for pattern in selected.get("assets", []):
                matches = sorted(ROOT.glob(pattern))
                if not matches:
                    raise EvidenceError(f"missing build asset pattern: {pattern}")
                files.extend(path for path in matches if path.is_file())
        except (OSError, ValueError, KeyError, TypeError) as exc:
            raise EvidenceError(f"unsupported or invalid CPU{cpu} tier {tier}: {exc}") from exc
        files += [manifest, ROOT / "tools/advanced.py", ROOT / "tools/advanced.mk"]
        if any(not path.is_relative_to(ROOT) for path in files):
            raise EvidenceError("build manifest contains a path outside the repository")
        return list(dict.fromkeys(files))
    if cpu not in (1, 2, 3, 4) or tier not in ("fast", "uvm", "unit", "soc"):
        raise EvidenceError("unsupported build CPU or verification tier")
    if (tier == "unit" and cpu not in (3, 4)) or (tier == "soc" and cpu != 4):
        raise EvidenceError("this CPU has no executable suite for the selected tier")
    core = f"cpu{cpu:02d}"
    # These are the compilation units in Makefile FAST/UVM, in compile order.
    if tier == "unit":
        if cpu == 4:
            files = ["cores/cpu04/rtl/" + name for name in
                     ("cpu04_pkg.sv", "cpu04_csr.sv", "cpu04_pmp.sv",
                      "cpu04_peripherals.sv", "cpu04_fabric.sv")]
        else:
            files = ["cores/cpu01/rtl/cpu01_pkg.sv", "cores/cpu02/rtl/cpu02_pkg.sv",
                     "cores/cpu03/rtl/cpu03_pkg.sv", "cores/cpu03/tb/cpu03_ref_pkg.sv",
                     "cores/cpu03/rtl/rv32c_decode.sv", "cores/cpu03/rtl/rv32m_iterative.sv",
                     "cores/cpu03/rtl/cpu03_cache.sv"]
        files.append(f"cores/{core}/tb/{core}_unit_tb.sv")
        return [ROOT / name for name in files]
    if cpu >= 3:
        files = ["cores/cpu01/rtl/cpu01_pkg.sv", "cores/cpu02/rtl/cpu02_pkg.sv", "cores/cpu03/rtl/cpu03_pkg.sv"]
        if cpu == 4:
            files.append("cores/cpu04/rtl/cpu04_pkg.sv")
        files += ["shared/rtl/rv32i_decode.sv", "shared/rtl/rv32i_alu.sv", "cores/cpu03/rtl/rv32c_decode.sv",
                  "cores/cpu03/rtl/rv32m_iterative.sv", "cores/cpu03/rtl/cpu03_cache.sv",
                  "cores/cpu03/rtl/cpu03_pipeline.sv", "cores/cpu03/rtl/cpu03_system.sv"]
        if cpu == 4:
            files += ["cores/cpu04/rtl/cpu04_csr.sv", "cores/cpu04/rtl/cpu04_pmp.sv", "cores/cpu04/rtl/cpu04_peripherals.sv",
                      "cores/cpu04/rtl/cpu04_fabric.sv", "cores/cpu04/rtl/cpu04_soc.sv"]
        files += [f"cores/{core}/rtl/{core}_core.sv", "cores/cpu03/tb/cpu03_ref_pkg.sv"]
        if cpu == 4:
            files.append("cores/cpu04/tb/cpu04_ref_pkg.sv")
        if tier == "uvm":
            files += ["cores/cpu03/verification/uvm/cpu03_uvm_if.sv",
                      "cores/cpu01/verification/uvm/cpu01_program_pkg.sv",
                      "cores/cpu03/verification/uvm/cpu03_uvm_pkg.sv"]
            if cpu == 4:
                files += ["cores/cpu04/verification/uvm/cpu04_state_if.sv", "cores/cpu04/verification/uvm/cpu04_uvm_pkg.sv"]
            files.append(f"cores/{core}/verification/uvm/{core}_uvm_top.sv")
        else:
            suffix = "" if tier == "fast" else f"_{tier}"
            files.append(f"cores/{core}/tb/{core}{suffix}_tb.sv")
        if tier == "soc":
            files += [f"cores/{core}/firmware/{name}" for name in
                      ("protected_demo.hex", "protected_demo.S", "protected_demo.json", "build_image.py")]
        return [ROOT / name for name in files]
    files = ["cores/cpu01/rtl/cpu01_pkg.sv", "shared/rtl/rv32i_decode.sv", "shared/rtl/rv32i_alu.sv"]
    if cpu == 2:
        files.append("cores/cpu02/rtl/cpu02_pkg.sv")
    files.extend([f"cores/{core}/rtl/{core}_core.sv", "cores/cpu01/tb/cpu01_ref_pkg.sv"])
    if tier == "fast":
        files.append(f"cores/{core}/tb/{core}_tb.sv")
    else:
        files.extend([
            f"cores/{core}/verification/uvm/{core}_uvm_if.sv",
            "cores/cpu01/verification/uvm/cpu01_program_pkg.sv",
            f"cores/{core}/verification/uvm/{core}_uvm_pkg.sv",
            f"cores/{core}/verification/uvm/{core}_uvm_top.sv",
        ])
    return [ROOT / name for name in files]


def _tool_info(verilator: str | Path) -> dict[str, str]:
    text = str(verilator)
    if "/" not in text and not Path(text).is_absolute():
        found = shutil.which(text)
        if found is None:
            raise EvidenceError(f"Verilator executable not found: {text}")
        path = _absolute(found)
    else:
        path = _absolute(verilator)
    digest = _sha256(path)
    try:
        result = subprocess.run(
            [str(path), "--version"], check=True, text=True,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=20,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        raise EvidenceError(f"cannot identify Verilator {_stored_path(path)}: {exc}") from exc
    version = result.stdout.strip() or result.stderr.strip()
    if not version:
        raise EvidenceError("Verilator --version returned no version")
    return {"path": _stored_path(path), "sha256": digest, "version": version}


def _snapshot(cpu: int, tier: str, verilator: str | Path, uvm_home: Path | None) -> dict[str, Any]:
    result: dict[str, Any] = {
        "cpu": cpu, "tier": tier,
        "source_hashes": {_stored_path(path): _sha256(path) for path in _sources(cpu, tier)},
        "tool": _tool_info(verilator),
        "uvm_home": None,
        "dependency_hashes": {},
    }
    if tier == "uvm":
        if uvm_home is None:
            raise EvidenceError("--uvm-home is required for a UVM build")
        home = _absolute(uvm_home)
        if not (home / "src/uvm_pkg.sv").is_file():
            raise EvidenceError(f"missing UVM package under {_stored_path(home)}")
        result["uvm_home"] = _stored_path(home)
        result["dependency_hashes"] = {
            path.relative_to(home).as_posix(): _sha256(path)
            for path in sorted((home / "src").rglob("*")) if path.is_file()
        }
    elif uvm_home is not None:
        raise EvidenceError("--uvm-home is only applicable to tier uvm")
    return result


def _check_inputs(document: dict[str, Any]) -> dict[str, Any]:
    try:
        previous = document["inputs"]
        home = previous["uvm_home"]
        current = _snapshot(
            previous["cpu"], previous["tier"], _load_path(previous["tool"]["path"]),
            None if home is None else _load_path(home),
        )
        if previous != current or document["input_fingerprint"] != _fingerprint(current):
            raise EvidenceError("stale build: RTL, verification source, UVM dependency, or simulator changed; rebuild")
    except (KeyError, TypeError) as exc:
        raise EvidenceError("invalid build input manifest") from exc
    return current


def begin_build(cpu: int, tier: str, binary: Path, verilator: str, uvm_home: Path | None = None) -> None:
    binary = _absolute(binary)
    # A failed or interrupted rebuild must not leave an earlier build approved.
    _sidecar(binary, ".build.json").unlink(missing_ok=True)
    _sidecar(binary, ".inputs.json").unlink(missing_ok=True)
    inputs = _snapshot(cpu, tier, verilator, uvm_home)
    _write_json(_sidecar(binary, ".inputs.json"), {
        "schema_version": SCHEMA_VERSION, "kind": "build_inputs", "captured_at": _now(),
        "binary": _stored_path(binary), "inputs": inputs,
        "input_fingerprint": _fingerprint(inputs),
    })


def finish_build(binary: Path) -> dict[str, Any]:
    binary = _absolute(binary)
    record = _document(_sidecar(binary, ".inputs.json"), "build_inputs")
    if record.get("binary") != _stored_path(binary):
        raise EvidenceError("build input snapshot belongs to another binary")
    inputs = _check_inputs(record)
    binary_hash = _sha256(binary, nonempty=True)
    identity = {"binary": _stored_path(binary), "binary_sha256": binary_hash,
                "input_fingerprint": _fingerprint(inputs)}
    result = {
        "schema_version": SCHEMA_VERSION, "kind": "build", "finished_at": _now(),
        **identity, "build_fingerprint": _fingerprint(identity), "inputs": inputs,
    }
    _write_json(_sidecar(binary, ".build.json"), result)
    return result


def check_build(binary: Path) -> dict[str, Any]:
    binary = _absolute(binary)
    result = _document(_sidecar(binary, ".build.json"), "build")
    if result.get("binary") != _stored_path(binary):
        raise EvidenceError("build manifest belongs to another binary")
    _check_inputs(result)
    identity = {"binary": _stored_path(binary), "binary_sha256": _sha256(binary, nonempty=True),
                "input_fingerprint": result.get("input_fingerprint")}
    if result.get("binary_sha256") != identity["binary_sha256"] or result.get("build_fingerprint") != _fingerprint(identity):
        raise EvidenceError(f"binary changed or build manifest is inconsistent: {_stored_path(binary)}")
    return result


def record_run(binary: Path, log: Path, coverage: Path | None, runners: list[Path],
               result: str, command: list[str]) -> dict[str, Any]:
    binary, log = _absolute(binary), _absolute(log)
    manifest = _sidecar(log, ".run.json")
    manifest.unlink(missing_ok=True)
    if result not in ("pass", "expected_failure") or not command or not runners:
        raise EvidenceError("a run needs a validated result, command, and at least one runner")
    if result == "expected_failure" and coverage is not None:
        raise EvidenceError("expected-failure runs cannot contribute coverage")
    build = check_build(binary)
    runner_hashes = {_stored_path(path): _sha256(_absolute(path)) for path in [*runners, THIS_FILE]}
    coverage = None if coverage is None else _absolute(coverage)
    record = {
        "schema_version": SCHEMA_VERSION, "kind": "run", "recorded_at": _now(),
        "result": result, "cpu": build["inputs"]["cpu"], "tier": build["inputs"]["tier"],
        "binary": _stored_path(binary), "binary_sha256": build["binary_sha256"],
        "build_manifest": _stored_path(_sidecar(binary, ".build.json")),
        "input_fingerprint": build["input_fingerprint"], "build_fingerprint": build["build_fingerprint"],
        "log": _stored_path(log), "log_sha256": _sha256(log, nonempty=True),
        "coverage": None if coverage is None else _stored_path(coverage),
        "coverage_sha256": None if coverage is None else _sha256(coverage, nonempty=True),
        "runner_hashes": runner_hashes, "runner_fingerprint": _fingerprint(runner_hashes),
        "command": command,
    }
    _write_json(manifest, record)
    return record


def validate_run(log: Path, coverage: Path | None = None, binary: Path | None = None) -> dict[str, Any]:
    """Return compact run metadata; raise EvidenceError for any stale input.

    Recorded coverage is checked even when the caller omits the coverage
    argument. Providing coverage or binary additionally requires that exact
    artifact, so another run's valid provenance cannot be substituted.
    """
    log = _absolute(log)
    record = _document(_sidecar(log, ".run.json"), "run")
    try:
        if record["log"] != _stored_path(log) or record["log_sha256"] != _sha256(log, nonempty=True):
            raise EvidenceError(f"log changed or run manifest belongs to another log: {_stored_path(log)}")
        stored_binary = _load_path(record["binary"])
        if binary is not None and _absolute(binary) != stored_binary:
            raise EvidenceError("run was produced by another binary")
        build = check_build(stored_binary)
        for key in ("binary_sha256", "input_fingerprint", "build_fingerprint"):
            if record[key] != build[key]:
                raise EvidenceError(f"run {key} differs from the current build")
        if (record["build_manifest"] != _stored_path(_sidecar(stored_binary, ".build.json")) or
                record["cpu"] != build["inputs"]["cpu"] or record["tier"] != build["inputs"]["tier"]):
            raise EvidenceError("run/build identity is inconsistent")
        if record["result"] not in ("pass", "expected_failure"):
            raise EvidenceError("run does not contain a validated result")
        if not isinstance(record["command"], list) or not record["command"] or not all(
            isinstance(arg, str) for arg in record["command"]
        ):
            raise EvidenceError("run has no exact command vector")
        stored_coverage = record["coverage"]
        if coverage is not None and (stored_coverage is None or _load_path(stored_coverage) != _absolute(coverage)):
            raise EvidenceError("coverage belongs to another run")
        if stored_coverage is not None:
            if record["result"] != "pass":
                raise EvidenceError("expected-failure coverage cannot be accepted")
            if record["coverage_sha256"] != _sha256(_load_path(stored_coverage), nonempty=True):
                raise EvidenceError("coverage changed after its validated run")
        elif record["coverage_sha256"] is not None:
            raise EvidenceError("coverage hash has no associated file")
        runners = record["runner_hashes"]
        if not isinstance(runners, dict) or _stored_path(THIS_FILE) not in runners:
            raise EvidenceError("run lacks provenance-helper identity")
        if record["runner_fingerprint"] != _fingerprint(runners):
            raise EvidenceError("runner fingerprint is inconsistent")
        for path, digest in runners.items():
            if _sha256(_load_path(path)) != digest:
                raise EvidenceError(f"runner changed after run: {path}")
    except (KeyError, TypeError) as exc:
        raise EvidenceError("incomplete or invalid run manifest") from exc
    return record


def check_coverage(binary: Path, directory: Path) -> list[dict[str, Any]]:
    directory = _absolute(directory)
    build = check_build(binary)
    if build["inputs"]["tier"] != "uvm":
        raise EvidenceError("coverage merge requires a UVM build")
    files = sorted(directory.rglob("*.dat"))
    if not files:
        raise EvidenceError(f"no coverage databases in {_stored_path(directory)}")
    records = []
    for coverage in files:
        if "mutation" in coverage.name.lower():
            raise EvidenceError(f"mutation coverage is forbidden: {coverage.name}")
        log = directory.parent / "results" / (coverage.stem + ".log")
        record = validate_run(log, coverage=coverage, binary=binary)
        if record["result"] != "pass" or record["tier"] != "uvm":
            raise EvidenceError(f"coverage does not come from a positive UVM run: {coverage.name}")
        if record["build_fingerprint"] != build["build_fingerprint"]:
            raise EvidenceError("coverage databases mix different builds")
        records.append(record)
    return records


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    begin = commands.add_parser("begin-build", help="snapshot inputs and invalidate an earlier build stamp")
    begin.add_argument("--cpu", type=int, choices=(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12), required=True)
    begin.add_argument("--tier", choices=("fast", "uvm", "unit", "soc", "arch", "fp", "l2", "inherited", "smp", "execution", "unit-small", "lsq", "cache", "frontend", "predictor", "wide"), required=True)
    begin.add_argument("--binary", type=Path, required=True)
    begin.add_argument("--verilator", required=True)
    begin.add_argument("--uvm-home", type=Path)
    for name in ("finish-build", "check-build"):
        child = commands.add_parser(name)
        child.add_argument("--binary", type=Path, required=True)
    run = commands.add_parser("record-run", help="record evidence only after a trusted runner validates PASS")
    run.add_argument("--binary", type=Path, required=True)
    run.add_argument("--log", type=Path, required=True)
    run.add_argument("--coverage", type=Path)
    run.add_argument("--runner", type=Path, action="append", required=True)
    run.add_argument("--result", choices=("pass", "expected_failure"), required=True)
    run.add_argument("--command", nargs=argparse.REMAINDER, required=True)
    coverage = commands.add_parser("check-coverage")
    coverage.add_argument("--binary", type=Path, required=True)
    coverage.add_argument("--directory", type=Path, required=True)
    args = parser.parse_args(argv)
    try:
        if args.action == "begin-build":
            begin_build(args.cpu, args.tier, args.binary, args.verilator, args.uvm_home)
        elif args.action == "finish-build":
            finish_build(args.binary)
        elif args.action == "check-build":
            check_build(args.binary)
        elif args.action == "record-run":
            command = args.command[1:] if args.command[:1] == ["--"] else args.command
            record_run(args.binary, args.log, args.coverage, args.runner, args.result, command)
        elif args.action == "check-coverage":
            records = check_coverage(args.binary, args.directory)
            print(f"PASS: validated {len(records)} coverage databases against current build inputs")
            return 0
    except (EvidenceError, OSError) as exc:
        print(f"FAIL: provenance: {exc}", file=sys.stderr)
        return 2
    print(f"PASS: provenance {args.action}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
