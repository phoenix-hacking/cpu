"""Check that passing summaries cannot conceal missing events or changed RTL."""
from copy import deepcopy
import json
from run import RESULT, validate

base = json.loads(RESULT.read_text())
validate(base)
cases = [
    lambda d: d["source_hashes"].pop("cores/cpu21/rtl/cpu21_rwq.sv"),
    lambda d: d["banks"].pop(),
    lambda d: d["runs"].pop(),
    lambda d: d["runs"][0]["fields"].pop(),
    lambda d: d["runs"][5]["total"].update(completed=0),
    lambda d: d["runs"][8]["mix"].update(p99=0),
    lambda d: d["systems"][0].update(harts=63),
    lambda d: d["uvm"]["hits"].__setitem__(4, 0),
    lambda d: d["mutants"].update(age=d["mutants"]["identity"]),
    lambda d: d["cells"].clear(),
    lambda d: d.update(stage_graduation="checked"),
]
for i, change in enumerate(cases):
    data = deepcopy(base)
    change(data)
    try:
        validate(data)
    except ValueError:
        continue
    raise SystemExit(f"archive control {i} went undetected")
print(f"CPU21 rejected {len(cases)} damaged or overstated records")
