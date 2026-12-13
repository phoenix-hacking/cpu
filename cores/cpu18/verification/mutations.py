"""Change one RTL behavior per disposable build and require the first failure."""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

MUTANTS = {
    "skip_ack": ("dir_mshr", "assign eligible_o=busy_o && waiting_o==0 && !waiting_data",
                 "assign eligible_o=busy_o && unsent==0 && !waiting_data", "C18_EARLY_GRANT"),
    "wrong_owner": ("directory", "updated.owner=job.key.src;",
                    "updated.owner=job.key.src ^ 3'd1;", "C18_OWNER"),
    "dirty_twice": ("core", "assign finish[i]=(|publish) && result[winner].key.src==i;",
                    """logic duplicate_q;
    always_ff @(posedge clk_i)
      duplicate_q<=rst_ni && (|publish) && result[winner].key.src==i && event_o[winner].work.need_data;
    assign finish[i]=((|publish) && result[winner].key.src==i) || duplicate_q;""", "C18_ENDPOINT_TERMINAL"),
    "lose_sharers": ("directory", "if(!updated.modified) updated.owner=0;",
                     """if(!updated.modified) updated.owner=0;
    if(job.req.op==DROP_DATA && match) updated.copies=0;""", "C18_SHARERS"),
    "omit_snoop": ("core", "assign snoop_mask_o=committing.work.probes |",
                   "assign snoop_mask_o=8'd0 |", "C18_SNOOP_RECIPIENTS"),
    "ignore_generation": ("dir_mshr", "replay_i.key!=work_o.key",
                          "replay_i.key.tid!=work_o.key.tid", "C18_REPLAY_ACCEPTED"),
}


def invoke(binary, agents, seed, control=True):
    args = [str(binary), f"+AGENTS={agents}", f"+SEED={seed}", "+WAVE=2"]
    if control:
        args.append("+CONTROL")
    return subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=90)


def mutations(verilator, jobs):
    logs = {}
    for n in (3, 8):
        run = invoke("obj_dir/fast/sim", n, 18)
        if run.returncode or f"C18_CONTROL_PASS agents={n} seed=18 completed=5" not in run.stdout:
            raise ValueError("baseline failed " + run.stdout[-400:])
    sources = [p for p in Path("fast.f").read_text().splitlines()
               if (p.startswith("rtl/cpu18_") and not p.endswith(("_processor.sv", "_system.sv", "_tile.sv")))
               or p.startswith("tb/")]
    for name, (module, before, after, fatal) in MUTANTS.items():
        with tempfile.TemporaryDirectory(dir="obj_dir") as tmp:
            root = Path(tmp)
            for src in sources:
                (root/src).parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(src, root/src)
            path = root/f"rtl/cpu18_{module}.sv"
            contents = path.read_text()
            if contents.count(before) != 1:
                raise ValueError("mutation site changed " + name)
            path.write_text(contents.replace(before, after))
            build = subprocess.run([verilator, "--binary", "--timing", "--assert", "-j", str(jobs),
                                    "-MAKEFLAGS", "OPT_FAST=-O0 OPT_SLOW=-O0", "--unroll-count", "4",
                                    "--output-groups", "24", "--output-groups-size", "4194304",
                                    "--top-module", "cpu18_tb", *sources, "-o", "sim"],
                                   cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            if build.returncode:
                raise RuntimeError(build.stdout[-1800:])
            logs[name] = {}
            for n in (3, 8):
                trial = invoke(root/"obj_dir/sim", n, 18, name != "ignore_generation")
                first = next((l for l in trial.stdout.splitlines() if "%Fatal:" in l), "")
                if trial.returncode == 0 or not re.search(r": "+fatal+r"\b", first):
                    raise ValueError(f"{name} at {n} unexpected failure: {trial.stdout[-500:]}")
                logs[name][str(n)] = first
                print("C18_MUTANT", name, n, first, flush=True)
    return logs
