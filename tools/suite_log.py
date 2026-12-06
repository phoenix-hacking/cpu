#!/usr/bin/env python3
"""Reject truncated, duplicated or vacuous standalone/unit/SoC success logs.

This validates reported execution obligations, not source provenance. Runners
record provenance only after this check; reports repeat it and validate the
binary, source, runner, log and coverage hashes through evidence.validate_run.
"""
from __future__ import annotations

import argparse
from collections import Counter
from pathlib import Path
import re
import sys
from typing import Any


class SuiteLogError(ValueError):
    """A suite did not report its complete required observations."""


BASE_OPERATIONS = (
    "LUI", "AUIPC", "JAL", "JALR", "BEQ", "BNE", "BLT", "BGE", "BLTU", "BGEU",
    "LB", "LH", "LW", "LBU", "LHU", "SB", "SH", "SW", "ADDI", "SLTI", "SLTIU",
    "XORI", "ORI", "ANDI", "SLLI", "SRLI", "SRAI", "ADD", "SUB", "SLL", "SLT",
    "SLTU", "XOR", "SRL", "SRA", "OR", "AND", "FENCE", "ECALL", "EBREAK",
)
CPU04_CORE_REQUIREMENTS = (1, 2, 3, 4, 5, 6, 11, 12)


def _one(text: str, heading: str, pattern: str) -> dict[str, int]:
    lines = [line for line in text.splitlines() if line.startswith(heading)]
    if len(lines) != 1:
        raise SuiteLogError(f"expected one {heading.strip()!r} summary, found {len(lines)}")
    match = re.fullmatch(pattern, lines[0])
    if not match:
        raise SuiteLogError(f"malformed {heading.strip()!r} summary")
    return {name: int(value) for name, value in match.groupdict().items()}


def _positive(values: dict[str, Any], *names: str) -> None:
    for name in names:
        if not isinstance(values.get(name), int) or values[name] <= 0:
            raise SuiteLogError(f"required observation {name!r} is missing or zero")


def _cover(text: str, names: tuple[str, ...], category: str | None = None) -> dict[str, int]:
    counts: Counter[str] = Counter()
    hits: dict[str, int] = {}
    expected = set(names)
    for line in text.splitlines():
        match = re.fullmatch(r"COVER\s+(\S+)\s+([0-9]+)", line)
        if match and match[1] in expected:
            counts[match[1]] += 1
            hits[match[1]] = int(match[2])
        elif category and line.startswith("COVER " + category):
            raise SuiteLogError(f"unexpected or malformed coverage observation: {line}")
    if any(counts[name] != 1 or hits.get(name, 0) <= 0 for name in names):
        missing = [name for name in names if counts[name] != 1 or hits.get(name, 0) <= 0]
        raise SuiteLogError("missing, duplicated or zero coverage observations: " + ", ".join(missing))
    return hits


def _mechanisms(text: str, core: str) -> dict[str, Any]:
    heading = f"COVER {core.upper()} mechanisms "
    lines = [line[len(heading):] for line in text.splitlines() if line.startswith(heading)]
    if len(lines) != 1:
        raise SuiteLogError(f"expected exactly one {core} mechanism summary")
    result: dict[str, Any] = {}
    for token in lines[0].split():
        match = re.fullmatch(r"([a-z_]+)=([0-9]+)(?:/([0-9]+))?", token)
        if not match or match[1] in result:
            raise SuiteLogError(f"malformed or duplicate mechanism token: {token}")
        result[match[1]] = (int(match[2]) if match[3] is None else
                            {"hit": int(match[2]), "defined": int(match[3])})
    return result


def _fast(core: str, text: str) -> dict[str, Any]:
    prefix = core.upper()
    all_summaries = re.findall(r"^PASS CPU[0-9]+ tests=.*$", text, re.M)
    if len(all_summaries) != 1:
        raise SuiteLogError("expected exactly one standalone CPU summary")
    start = rf"PASS {prefix} tests=(?P<tests>[0-9]+) compared_events=(?P<compared_events>[0-9]+) "
    tail = r"seed=(?P<seed>[0-9]+) stalls=(?P<stalls>[01]) max_delay=(?P<max_delay>[0-9]+)"
    if core in ("cpu01", "cpu02"):
        pattern = start + r"base_operations=40/40 illegal_encodings=(?P<illegal_encodings>[0-9]+) " + tail
    elif core == "cpu03":
        pattern = start + (r"base_operations=40/40 illegal_encodings=(?P<illegal_encodings>[0-9]+) "
                           r"m_operations=8/8 compressed_families=26/26 ") + tail
    else:
        pattern = start + (r"csr_forms=6/6 sync_traps=(?P<sync_traps>[0-9]+) "
                           r"interrupt_traps=(?P<interrupt_traps>[0-9]+) "
                           r"pmp_denials=(?P<pmp_denials>[0-9]+) ") + tail
    summary = _one(text, f"PASS {prefix} tests=", pattern)
    _positive(summary, "tests", "compared_events")
    if core in ("cpu01", "cpu02", "cpu03"):
        _positive(summary, "illegal_encodings")
        summary.update(base_operations_hit=40, base_operations_defined=40)
    result: dict[str, Any] = {"summary": summary}
    # Keep CPU1/CPU2's existing runner gate; their more detailed report checks
    # remain in report-results.py and their established verification campaigns.
    if core == "cpu01":
        return result
    if core == "cpu02":
        result["requirements_exercised"] = _cover(text, tuple(f"CPU02-V{i:03d}" for i in range(1, 13)), "CPU02-V")
        return result
    if summary["compared_events"] < summary["tests"]:
        raise SuiteLogError("fewer architectural comparisons than completed test programs")
    mechanisms = _mechanisms(text, core)
    result["mechanisms"] = mechanisms
    if core == "cpu03":
        if summary["illegal_encodings"] != 13:
            raise SuiteLogError("CPU3 must execute all 13 inherited illegal-encoding cases")
        summary.update(m_operations_hit=8, m_operations_defined=8,
                       compressed_families_hit=26, compressed_families_defined=26)
        result["base_operation_hits"] = _cover(text, BASE_OPERATIONS)
        result["multiply_divide_hits"] = _cover(text, tuple(f"CPU03-M{i}" for i in range(8)), "CPU03-M")
        result["compressed_family_hits"] = _cover(text, tuple(f"CPU03-C{i:02d}" for i in range(26)), "CPU03-C")
        result["requirements_exercised"] = _cover(text, tuple(f"CPU03-V{i:03d}" for i in range(1, 13)), "CPU03-V")
        _positive(mechanisms, "wb_words", "m_busy", "cache_busy", "compressed", "full", "split", "fence_i")
        held_field = "held"
    else:
        summary.update(csr_forms_hit=6, csr_forms_defined=6)
        _positive(summary, "sync_traps", "interrupt_traps", "pmp_denials")
        result["csr_form_hits"] = _cover(text, tuple(f"CPU04-CSR{i}" for i in range(6)), "CPU04-CSR")
        result["requirements_exercised"] = _cover(text, tuple(f"CPU04-V{i:03d}" for i in CPU04_CORE_REQUIREMENTS), "CPU04-V")
        if mechanisms.get("csr_forms") != {"hit": 6, "defined": 6}:
            raise SuiteLogError("CPU4 mechanism summary does not contain all six CSR forms")
        _positive(mechanisms, "sync_traps", "interrupt_traps", "mret", "pmp_fetch", "pmp_load",
                  "pmp_store", "debug_stops", "debug_steps", "resets", "compressed", "full",
                  "split", "wb_words", "m_busy", "cache_busy")
        if (summary["sync_traps"] != mechanisms["sync_traps"] or
                summary["interrupt_traps"] != mechanisms["interrupt_traps"] or
                summary["pmp_denials"] != sum(mechanisms[name] for name in ("pmp_fetch", "pmp_load", "pmp_store"))):
            raise SuiteLogError("CPU4 mechanism counts disagree with its final summary")
        if mechanisms.get("sleeping") not in (0, 1):
            raise SuiteLogError("CPU4 must report its final sleep state")
        held_field = "stalls"
    if not isinstance(mechanisms.get(held_field), int):
        raise SuiteLogError("missing held-request observation")
    if summary["stalls"]:
        _positive(mechanisms, held_field)
    return result


def _cpu03_unit(text: str) -> dict[str, Any]:
    c = _one(text, "CPU03_UNIT_C PASS ", r"CPU03_UNIT_C PASS patterns=(?P<patterns>[0-9]+) legal=(?P<legal>[0-9]+) families=(?P<families>[0-9]+)")
    m = _one(text, "CPU03_UNIT_M PASS ", r"CPU03_UNIT_M PASS operations=(?P<operations>[0-9]+) aborts=(?P<aborts>[0-9]+) resets=(?P<resets>[0-9]+)")
    cache = _one(text, "CPU03_UNIT_CACHE PASS ", r"CPU03_UNIT_CACHE PASS transactions=(?P<transactions>[0-9]+) reset_phases=(?P<reset_phases>[0-9]+) bus_reads=(?P<bus_reads>[0-9]+) bus_writes=(?P<bus_writes>[0-9]+)")
    summary = _one(text, "CPU03_UNIT PASS ", r"CPU03_UNIT PASS compressed=(?P<compressed>[0-9]+) arithmetic=(?P<arithmetic>[0-9]+) aborts=(?P<aborts>[0-9]+) resets=(?P<resets>[0-9]+) cache_transactions=(?P<cache_transactions>[0-9]+)")
    _positive(c, *c)
    _positive(m, *m)
    _positive(cache, *cache)
    _positive(summary, *summary)
    if c["patterns"] != 49152 or c["families"] != 26 or c["legal"] >= c["patterns"]:
        raise SuiteLogError("CPU3 compressed unit must enumerate all compressed encodings and 26 legal families")
    if m["operations"] < 1456 or m["aborts"] < 40 or m["resets"] < 8:
        raise SuiteLogError("CPU3 arithmetic corner/abort/reset campaign is incomplete")
    if cache["transactions"] < 51 or cache["reset_phases"] < 8:
        raise SuiteLogError("CPU3 cache ownership/error/reset campaign is incomplete")
    expected = {"compressed": c["patterns"], "arithmetic": m["operations"], "aborts": m["aborts"],
                "resets": m["resets"] + cache["reset_phases"], "cache_transactions": cache["transactions"]}
    if summary != expected:
        raise SuiteLogError("CPU3 unit aggregate disagrees with its component summaries")
    return {"summary": summary, "compressed": c, "arithmetic": m, "cache": cache}


def validate_suite_log(core: str, tier: str, text: str) -> dict[str, Any]:
    """Return validated counts; never accept a bare simulator zero exit."""
    if re.search(r"%Error:|%Fatal:|^FAIL(?:\s|:)|^Aborting\.\.\.", text, re.M):
        raise SuiteLogError("log contains a simulator or suite failure")
    if core in ("cpu03", "cpu04"):
        summaries = re.findall(r"^(?:PASS CPU[0-9]+(?:_(?:UNIT|SOC))? .*|CPU[0-9]+_UNIT(?:_[A-Z]+)? PASS .*)$", text, re.M)
        headings = (["CPU03_UNIT_C PASS ", "CPU03_UNIT_M PASS ", "CPU03_UNIT_CACHE PASS ", "CPU03_UNIT PASS "]
                    if (core, tier) == ("cpu03", "unit") else
                    [f"PASS {core.upper()}{'' if tier == 'fast' else '_' + tier.upper()} "])
        if len(summaries) != len(headings) or any(sum(line.startswith(heading) for line in summaries) != 1 for heading in headings):
            raise SuiteLogError("suite contains missing, mixed or duplicate CPU summaries")
    if tier == "fast" and core in ("cpu01", "cpu02", "cpu03", "cpu04"):
        return _fast(core, text)
    if (core, tier) == ("cpu03", "unit"):
        return _cpu03_unit(text)
    if (core, tier) == ("cpu04", "unit"):
        summary = _one(text, "PASS CPU04_UNIT ", r"PASS CPU04_UNIT checks=(?P<checks>[0-9]+)")
        if summary["checks"] < 454:
            raise SuiteLogError("CPU4 CSR/PMP/device unit campaign did not complete its 454-check baseline")
        return {"summary": summary}
    if (core, tier) == ("cpu04", "soc"):
        summary = _one(text, "PASS CPU04_SOC ",
                       r"PASS CPU04_SOC compared_events=(?P<compared_events>[0-9]+) checks=(?P<checks>[0-9]+) "
                       r"traps=(?P<traps>[0-9]+) dma_bytes=(?P<dma_bytes>[0-9]+) uart_bytes=(?P<uart_bytes>[0-9]+) "
                       r"sleep_cycles=(?P<sleep_cycles>[0-9]+) held=(?P<held>[0-9]+) seed=(?P<seed>[0-9]+)")
        _positive(summary, *summary)
        return {"summary": summary}
    raise SuiteLogError(f"unsupported suite {core}/{tier}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("core", choices=("cpu01", "cpu02", "cpu03", "cpu04"))
    parser.add_argument("tier", choices=("fast", "unit", "soc"))
    parser.add_argument("log", type=Path)
    args = parser.parse_args()
    try:
        validate_suite_log(args.core, args.tier, args.log.read_text())
    except (SuiteLogError, OSError) as exc:
        print(f"FAIL: {args.core}/{args.tier} nonvacuity: {exc}", file=sys.stderr)
        return 1
    print(f"PASS: {args.core}/{args.tier} complete nonvacuous suite summary")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
