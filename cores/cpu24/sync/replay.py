"""Rerun the integration gate. Save logs outside the source inputs."""
import argparse
import json
from pathlib import Path
import subprocess
import sys

from report import CORE, CPU, HERE, MODES, read_logs, score


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("guest", type=Path, help="pinned build directory containing cpu22.hex")
    parser.add_argument("--refresh", action="store_true",
                        help="explicitly replace the archived integration observations after success")
    args = parser.parse_args()
    logs = CORE/"obj_dir/sync-logs"
    logs.mkdir(exist_ok=True, parents=True)
    guest = str(args.guest.resolve())

    def execute(name, command, cwd=CORE):
        print("Running", name, flush=True)
        with (logs/(name+".log")).open("w") as stream:
            subprocess.run(command, cwd=cwd, stdout=stream, stderr=subprocess.STDOUT, check=True)

    make = ["make", "--no-print-directory"]
    sync = [*make, "-f", "sync/profiles.mk"]
    execute("hardware", [*make, "hardware-check", f"CPU={CPU}"], CORE.parent.parent)
    execute("uvm", [*make, "uvm", f"CPU={CPU}"], CORE.parent.parent)
    execute("build", [*sync, "firmware", "build"])
    execute("profiles", [*sync, "profiles"])
    execute("handoff", [*sync, "handoff"])
    modes = {"host": ["7"], "compact": ["7", "--vs", "--driver"],
             "paired": ["0", "--paired"], "retry": ["0", "--paired", "--retry"]}
    for mode in MODES:
        execute(mode, [sys.executable, "sync/kernel/run.py", guest, *modes[mode]])
    observed = read_logs(logs)
    score(observed)
    if args.refresh:
        subprocess.run([sys.executable, "sync/report.py", "--record", str(logs), "--parent"],
                       cwd=CORE, check=True)
    elif observed != json.loads((HERE/"observations.json").read_text()):
        raise SystemExit(f"Observations differ from the archive. Review {logs}")
    else:
        print(f"CPU{CPU} replay matched the cumulative archive")


if __name__ == "__main__":
    main()
