# CPU7 all-input pairing proof

This proof elaborates the current production `cpu07_pairing.sv` without changing
its functional behavior. Its independent legality and dependence oracle proves
that the pairing result is exactly the supported policy for all 32-bit words in
both lanes, all validity/fault flags, and resource availability. It proves that
RAW/WAW conflicts and both fault positions cannot be paired. The zero-register
case is checked separately. Since the supported policy rejects lane-to-lane RAW
pairs, a simultaneous pair never needs intra-pair forwarding.

The twelve concrete SAT models cover all eight policy outcomes and four accepted
corner cases. Two separately compiled copies of the actual production source
remove RAW rejection or younger-fault rejection. Each must produce a genuine
counterexample at the oracle; restoring the production input must prove again.
No bounded execution or fairness assumption is used for this combinational
proof. This artifact is one part of CPU07-G008; engine retirement, older-work
preservation, and service progress remain separate obligations.

Reproduce with the CPython 3.12 Linux wheel `pyosys==0.71.post40` (native Yosys
0.71+40 and built-in slang frontend):

```sh
python3 -m pip install --only-binary=:all: --target .tools/backlog5-formal pyosys==0.71.post40
python3 tools/cpu07-backlog5-pairing.py run --yosys-pythonpath .tools/backlog5-formal
python3 tools/cpu07-backlog5-pairing.py check
python3 tools/cpu07-backlog5-pairing.py self-test
```

The last two commands require only Python and retained files. They independently
regenerate exact source transformations and Yosys scripts, check the original
source identities, parse exact solver outcomes and cover-target inventory, and
bind every SAT witness. Failed commands, missing witnesses, altered source,
truncated records, and an attempted whole-G008 claim are rejected.
