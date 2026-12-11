#!/usr/bin/env python3
"""Assert exact inherited compatibility index rejection without writing source files."""
import copy
import importlib.util
from pathlib import Path

path = Path(__file__).resolve().with_name("cpu15-inherited-compatibility.py")
spec = importlib.util.spec_from_file_location("target", path)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def main():
    original = module.n.read
    module.collect(False)

    def duplicate(data):
        data["records"][1] = copy.deepcopy(data["records"][0])

    def missing(data):
        data["records"].pop()

    def changed_log(data):
        data["results"][0]["log_sha256"] = "0" * 63

    def overstated(data):
        data["stage_graduation"] = "pass"

    tests = (
        ("component-reuse.json", duplicate, "duplicate or unexpected"),
        ("component-reuse.json", missing, "not closed"),
        ("ablation-ftq8-pf1-ledger.json", changed_log, "exact original contract"),
        ("ablation-ftq8-pf1-ledger.json", overstated, "unbound compact"),
    )
    for name, mutate, reason in tests:
        def read(file):
            value = original(file)
            if Path(file).name == name:
                value = copy.deepcopy(value)
                mutate(value)
            return value
        module.n.read = read
        try:
            module.collect(False)
        except ValueError as error:
            if reason not in str(error):
                raise AssertionError(f"{mutate.__name__}: wrong rejection {error}") from error
        else:
            raise AssertionError(f"{mutate.__name__}: altered evidence was accepted")
        finally:
            module.n.read = original
    print("CPU15_INHERITED_COMPATIBILITY_CONTROLS_PASS controls=4 stage_graduation=open")


if __name__ == "__main__":
    main()
