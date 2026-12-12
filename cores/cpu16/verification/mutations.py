"""Build separate corrupted RTL copies and require a specific checker failure."""
import os
from pathlib import Path
import resource
import shutil
import subprocess
import tempfile

root = Path.cwd()
changes = [
    ("mask", "assign memory_enabled = op_q.unmasked || mask_bit(INDEX_BITS'(index_q));",
     "assign memory_enabled = 1'b1;", "CPU16_ELEMENT_INDEX"),
    ("element", "done_q.tag,index_q};", "done_q.tag,index_q+16'd1};", "CPU16_ELEMENT_INDEX"),
    ("restart", "start_q <= index_q;", "start_q <= 0;", "CPU16_RESTART_INDEX"),
    ("masked-add", "ADD:    result_o = left_i + right_i;",
     "ADD:    result_o = left_i - right_i;", "CPU16_STORE_DATA"),
    ("epoch", "rsp_i.id == req_o.id", "rsp_i.id.tag == req_o.id.tag && rsp_i.id.element == req_o.id.element",
     "CPU16_STALE_OWNER"),
]
resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
for name, old, new, expected in changes:
    with tempfile.TemporaryDirectory(prefix="cpu16-") as tmp:
        stage = Path(tmp)
        paths = [*Path("fast.f").read_text().splitlines(), "fast.f", "rtl.f", "Makefile", "verification.mk", "tops.mk"]
        for source in paths:
            (stage / source).parent.mkdir(exist_ok=True, parents=True)
            shutil.copyfile(source, stage / source)
        src = stage / "rtl" / ("cpu16_lane.sv" if name == "masked-add" else "cpu16_core.sv")
        text = src.read_text()
        if text.count(old) != 1:
            raise SystemExit(f"stale mutation {name}")
        src.write_text(text.replace(old, new))
        binary = "obj_dir/256-2/fast/sim"
        log = root / "obj_dir" / f"mutation-{name}.log"
        log.parent.mkdir(exist_ok=True)
        with log.open("w") as handle:
            subprocess.run(["make", binary, f"VERILATOR={os.environ['VERILATOR']}",
                            "LANES=2", "VLEN=256"], cwd=stage, stdout=handle,
                           stderr=subprocess.STDOUT, check=True)
        result = subprocess.run([binary, "+SEED=1"], cwd=stage, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True, timeout=120)
        with log.open("a") as handle:
            handle.write(result.stdout)
        errors = [s for s in result.stdout.splitlines() if "%Error" in s or "%Fatal" in s]
        if not result.returncode or not errors or expected not in errors[0] or "CPU16_PASS" in result.stdout:
            raise SystemExit(f"{name}: expected {expected}, got {result.stdout[-600:]}")
        print(f"CPU16_MUTATION_PASS {name} {expected}", flush=True)
