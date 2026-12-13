# CPU3 compressed, fetch, cache and device closure

This campaign closes CPU03-V004/V005/V006/V007/V008/V009/V011/V012 and G005/G006.
No production RTL changes are made. V010's complete executable-code
representation/fence-timing cross remains open, as do the formal and complete
stage graduation obligations. This is verification closure, not twelve newly
found hardware defects.

## Measured products

* **V004:** the independent C decoder checks all 49,152 compressed encoding
  words. An independently enumerated family × legal/reserved × encoded register
  value × rs2-zero/nonzero partition selects 1,282 representatives. Every
  representative executes through the complete CPU at each halfword offset
  0/2/4/6/8/10/12/14: 10,256 cells, each with 33 independently checked
  retirements. Setup instructions initialize every nonzero register through the
  public ISA, and a 32-bit JAL redirects into the selected compressed case.
  Original encoding, expanded semantics, link/PC length and precise reserved
  traps are compared. Unknown families retain family=-1, rather than disappearing
  from the illegal partition. Register fields on unsupported forms are encoded
  fields, not fictitious implemented architectural operands.
* **V005:** all four halfword positions of a split 32-bit word in a 16-byte line,
  plus the 4-KiB boundary, are crossed with surviving/redirected work. Second-line
  misses run zero/3/30-cycle response holds and errors at each of four refill
  beats. There are 66 reachable cells. Within a line, the complete first refill
  has already supplied the second word: a second-word hit has a fixed local
  response and cannot receive a later external error. The blocking cache has
  one external owner, so reversed beat delivery is outside the supported
  protocol. The redirect program stalls an older load until the younger target
  reaches second-half assembly; the independent architectural model excludes
  the killed instruction and its errors. Original-PC and PC+2 fault attribution
  are checked. The post-redirect destination uses a different cache line from
  the deliberately failing wrong-path line.
* **V006:** both I/D cache configurations, both physical indices, hit versus
  different-tag conflict, and every reachable clean/dirty victim combination.
  I-cache dirty victims are impossible because READ_ONLY suppresses writes.
  There is exactly one replacement way. Every miss must read four words;
  every dirty eviction must write its original four words and victim address.
* **V007:** independently selected writeback and refill timing bins 0/1/9,
  subsequent hit/miss, and all fifteen nonzero dirty byte masks: 270 cells.
  A second demand remains valid and blocked throughout the first demand's
  writeback/refill, then is accepted and checked. One-owner caches cannot
  accept overlapping demands or interleave refill before dirty-writeback
  completion. Payload, victim bytes, acceptance, responses and persistence
  remain independently checked during every delay edge.
* **V008:** seven legal store width/lane combinations × five signed/unsigned
  load kinds × first/last word of a line × store hit/miss: 140 cells. Every
  legal load lane is read both before and after a conflicting eviction. FENCE.I
  finally flushes the data, after which backing bytes must match the independent
  architectural byte model. Unaligned halfword/word accesses do not cross lines
  in this implementation; they trap before a cache request.
* **V009:** every error beat, I/D configuration, reachable victim dirty state,
  and zero/three-cycle timing: 32 cells. Failed refills must miss and refill all
  four words on retry. Failed writebacks must retain a readable dirty victim
  and replay all four writes when retried. Already successful external write
  beats remain visible; the failing beat itself has no external effect. An
  additive full-core campaign observes the matching sixteen I/D × victim ×
  error-beat combinations as precise architectural traps under both timing
  schedules, including dirty writeback failures. It checks exact trap PC,
  original faulting instruction, data address, preserved destination and
  accepted-beat counts. Instruction errors are one-shot because legitimate
  younger speculative fetches may demand the same line while the fault drains.
* **V011:** reads/writes at both device-region ends, success/error and absent/
  present neighboring cached hits: sixteen cells per timing schedule. The real
  public core's 0x10000000–0x1fffffff attribute decoder is exercised against
  0x0ffffffc and 0x20000000 neighbors. Exact device bus counts, successful side
  effects, failed-write atomicity, and unchanged cache-hit counts reject
  prohibited allocation and duplicate device effects.
* **V012:** both I/D configurations, every reachable cache state, every beat of
  refill/writeback request and response states, one/three reset cycles, and
  old/new address reuse: 152 cells. Maintenance scanning and held demand or
  maintenance responses are included. Cold reset cancels both cache and
  responder, discards dirty data as specified, and preserves already completed
  external effects. After changing memory, reuse must perform a fresh four-beat
  refill, with no duplicate writeback. There is no unsupported late response
  injected after the declared joint reset.

The cache products contain 468 cells across the I and D configurations, including
G006's two experiment cells. The integrated products contain 10,494 cells and
run under two external memory schedules. Standalone cache results and full-core
retirement results are separate observations; neither is inferred from requested
stimulus alone.

## Failure/repair evidence and controlled experiment

Two isolated RTL mutations remove tag matching and install a partial failed
refill. The unchanged byte-value checker must reject each at `CACHE_VALUE`.
The unmodified RTL then passes the complete matching campaign; the production
file is never edited. Each mutation's source text, SHA-256, build command,
binary identity, exact raw failure and passing repair replay are retained.
G005 also archives the current canonical UVM bad-length/stale-owner controls
and their passing smoke control, including complete run/build provenance.
Those historical controls are validated against the unchanged current sources,
not silently regenerated from summary claims. These are deliberate defects for
checker sensitivity, not discovered field bugs.

G006 performs the same 32 checked reads of the same initialized word with the
same bus latency in uncached and cached modes: 288 versus 120 cycles and 32
versus four external reads. A separate alternating same-index, different-tag
working set demonstrates the direct-mapped conflict limit: 864 cycles and 128
external reads. The conflict workload is a capacity experiment, not a claimed
speedup comparison against different architectural work. I and D variants each
repeat these measurements; timing is derived from clocked demand completion.

Additional observation controls corrupt a cache value, compressed instruction
length, architectural load result and split-fetch record. Each must reach its
specific independent checker with one fatal and one matching simulator stop.
The controls earn no coverage credit.

```sh
python3 cores/cpu03/verification/backlog2/run.py run --verilator /path/to/verilator --jobs 2
python3 cores/cpu03/verification/backlog2/run.py check
python3 cores/cpu03/verification/backlog2/test_archive.py
```

`check` requires Python only. It verifies the exact enumerated cell inventory,
counts and argument plan, source and raw-log hashes, mutation source binding,
original UVM receipts, positive summaries, and exact negative signatures. All
new evidence is durable here. No old CPU3 backlog source or evidence is changed.

The retained initial receipt and validation-history entry document the stricter
build metadata audit: original binaries, compiler inputs/commands and raw logs
were revalidated unchanged. Only the additive full-core trap campaign required
new execution. Checks require an exact compiler/mutant inventory and bind every
run to the matching compiled source set, binary SHA-256 and build fingerprint.
