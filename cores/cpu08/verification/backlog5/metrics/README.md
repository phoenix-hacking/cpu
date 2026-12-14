# CPU8 separately observed scoreboard and head stalls

This replay derives its bench mechanically from the previously checked backlog4
ISA/concurrency bench. The only edits rename the top module and print the existing
backend debug counters. All instruction generation, memory schedules, reference
ISA comparisons, final-state comparisons, trace matching, and workload assertions
are unchanged. The parser requires every original reported measurement to match
the prior archive exactly.

Five controlled workloads each run with the normal concurrent backend and the
same production core constrained at dispatch to one outstanding operation. These
are controlled simulation costs, not application benchmark IPC estimates.

The new counters are reported independently:

- `raw_wait_cycles`: a cycle with at least one unissued unfinished entry whose
  captured sources are not all ready.
- `waw_blocked_lanes`: dispatch-lane opportunities blocked by an existing writer
  to the same architectural destination under CPU8's baseline WAW policy.
- `queue_full_blocked_lanes`: dispatch-lane opportunities blocked by queue capacity.
- `head_incomplete_cycles`: cycles with a valid oldest entry whose result is not
  yet complete, measured separately from the dispatch stall classes.
- `out_of_order_completions`: accepted completions for entries behind the head.

Counters may overlap in one clock and the lane counts must not be added to cycle
counts. Counter definitions are the unchanged production backend assignments,
which are included in the source fingerprint. The portable checker replays raw
logs, validates the mechanical observation transformation and the source/build/run
bindings, and rejects altered measurements and damaged run receipts.
