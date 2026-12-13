"""Independently remove or alter one observation at a time in memory."""
import copy
import json
from pathlib import Path

from run import ARCHIVE, mapping, validate


def main():
    original = json.loads(ARCHIVE.read_text())
    requirements = json.loads(Path("verification/requirements.json").read_text())
    validate(original)
    mapping(original, requirements)
    tests = [
        lambda r: r["cells"].pop("V001.0000"),
        lambda r: r.update(defined=0),
        lambda r: r.update(unhit=["V007.saturation"]),
        lambda r: r["source_hashes"].pop("cores/cpu18/rtl/cpu18_directory.sv"),
        lambda r: r["source_hashes"].update({"cores/cpu18/tb/cpu18_monitor.sv": "0"*64}),
        lambda r: r["raw"]["directed"].pop(),
        lambda r: r["raw"]["directed"][0]["events"][0].__setitem__(2, 407),
        lambda r: r["raw"]["directed"][-1].update(
            summary=r["raw"]["directed"][-1]["summary"].replace("full=108", "full=0")),
        lambda r: r["raw"]["system"].__setitem__(1, r["raw"]["system"][0]),
        lambda r: r["raw"]["stress"].pop(),
        lambda r: r["raw"]["stress"].__setitem__(2, r["raw"]["stress"][2].replace("peak=8", "peak=7")),
        lambda r: r["raw"]["negative"]["wrong_owner"].update({"3": r["raw"]["negative"]["skip_ack"]["3"]}),
        lambda r: r["raw"]["negative"]["dirty_twice"].pop("8"),
        lambda r: r["raw"]["wrap"].clear(),
        lambda r: r["raw"]["uvm"].__setitem__(65, "UVM_ERROR : 1"),
        lambda r: r["raw"]["native"].pop(),
        lambda r: r["raw"]["uvm"].__setitem__(0, "C18_UVM_BIN n=0 count=2"),
        lambda r: r.update(stage_graduation="checked"),
    ]
    for i, damage in enumerate(tests):
        record = copy.deepcopy(original)
        damage(record)
        try:
            validate(record)
        except ValueError:
            continue
        raise RuntimeError(f"accepted damaged archive #{i}")
    cross = requirements["requirements"][0]["interaction_evidence"][0]
    for field in ("required_cells", "hit_cells"):
        cross[field].pop()
    try:
        mapping(original, requirements)
    except ValueError:
        print(f"PASS CPU18 rejected {len(tests)+1} damaged records and mappings")
        return
    raise RuntimeError("accepted a reduced interaction denominator")


if __name__ == "__main__":
    main()
