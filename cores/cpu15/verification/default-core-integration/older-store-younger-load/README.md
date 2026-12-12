# CPU15 live younger load behind a physically held older write

Unlike the companion FENCE case, this program places the older store
immediately before the trained load and does not insert a FENCE. The
real older store's coherent response is withheld for 32 cycles. In
both prediction settings the independent observer sees the younger
load live in the ROB while the outstanding store still owns the head.

No speculative prediction is admitted around the unresolved write,
and the independent ISA and coherent store oracles check the correct
architectural ordering and value without differing traces. This is
one reachable same-address directed ordering schedule, not every
store/replay or memory traffic combination.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py .
