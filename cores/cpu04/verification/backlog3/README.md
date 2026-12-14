# CPU4 third backlog batch

This batch closes eight **existing** CPU4 requirements with executed production
RTL and independent SystemVerilog checks. The original requirement identifiers,
titles and interaction text are unchanged. It does not claim complete stage
qualification, a formal proof, ISA certification, or physical implementation.
Production RTL is unchanged; the deliberately broken peripheral is a separate
negative-control source under `mutants/`.

## Original requirements and measured interactions

| Requirement | Executed evidence |
|---|---|
| CPU04-V002 | 96 synchronous-trap cells: eight cause classes × M/U origin × direct/vectored `mtvec` × absent/ALU/divide older work. The younger register/store effects are forbidden. Every trap checks architectural PC, cause, CSR stack, destination mode, complete retirement and observed WB-only entry occupancy. |
| CPU04-V008 | 72 console FIFO cells and 192 GPIO cells: empty/normal/full queues, read-pop, TX ordering, IRQ enable/level transitions, held responses, RO/unknown-offset errors, byte strobes and W1C. The full SoC firmware checks actual console output and interrupt-driven device use. |
| CPU04-V009 | 96 DMA-copy cells: both buffer directions × four byte offsets × lengths 0/1/4/7 × three explicit wait schedules. The CPU port initializes/reads the same shared aperture before and after DMA ownership transfer. Exact write count, copied prefix and untouched guard bytes are checked; full SoC firmware programs and consumes the real DMA engine. |
| CPU04-V010 | 96 actual CPU instruction/PMP cells and 90 fabric-master cells. CPU accesses cross cacheable/shared/device regions, M/U, locked/unlocked PMP, permission, load/store and endpoint errors. PMP is configured through executed CSR instructions. Fabric tests exercise all three masters, allowed shared RAM, injected shared-RAM errors, MMIO, cached RAM and invalid addresses, verifying DMA rejection before downstream effects. |
| CPU04-V011 | 16 halt/drain/resume cells and 12 selected-instruction single-step cells. Halt overlaps fetch, multiply/divide or memory ownership; all steps have exactly one retirement or synchronous trap. Pending locally enabled software interrupts are held while global enable is off. Full SoC halt/step/resume retains timer and DMA/device checking. |
| CPU04-V012 | 20 joint core/cache/CSR/endpoint reset cells, 36 fabric/peripheral/DMA reset cells, and eight complete SoC reset/reboot cells. Actual SoC resets interrupt accepted fetch, DMA read, DMA write and sleeping firmware; the new epoch then completes the entire protected firmware workload with independent checking. |
| CPU04-G005 | An exact RTL mutation increments TX occupancy by two instead of one. The ordinary byte-count checker rejects it; the current production implementation passes the same complete matrix. Independent retirement and UART observer corruptions are also rejected. Original/mutant source, compiler, command, exit and precise assertion are retained. |
| CPU04-G006 | A controlled three-master arbitration experiment executes the same 24 writes and checks the same final bytes under serial and simultaneous presentation. Endpoint latency and response hold are fixed, maximum response ownership is one, and a continuously requesting master cannot be overtaken by more than two completed peers. Raw cycles are recorded without presenting this as physical performance. |

Each positive stage is run with `MAX_DELAY=0,SEED=1` and
`MAX_DELAY=7,SEED=42`. Device matrix delay bins are explicitly 0/3/13 held
response cycles and 0/3/11 memory response cycles; the outer schedule does not
change those explicit device experiments. There are 240 core cells, 488
device/fabric cells and eight full-SoC cells per schedule. Positive observations
are emitted only after the independent checks complete. Negatives never add
positive coverage.

## Reachability and supported scope

The private caches cannot hold the fixed shared DMA aperture
`0x20000000`–`0x20003fff`. Cached/dirty DMA-buffer ownership is therefore not an
available CPU4 mode. The tests exercise uncached handoff and actively reject DMA
access to cacheable RAM or MMIO. Changing CPU PMP does not create a DMA permission
model: CPU PMP and the DMA firewall are checked at their separate implemented
boundaries. A four-byte PMP data region can prevent whole-line allocation;
those legal uncached RAM stores are checked as direct authorized stores, not
misclassified as cache writebacks.

UART transport has four-byte RX/TX queues, not a baud-rate model. Empty, two-byte
and full queues define the three boundary classes. RO and unknown registers
produce bus errors; normal FIFO accesses do not invent unsupported error modes.
GPIO has a pending-event latch and byte-granular W1C, not a FIFO. Its finite
product instead crosses rising-edge presence, IRQ enable, byte lane, held
response and register operation.

The supported privilege origins are M and U. S/H-origin traps are not supported
by CPU4. Synchronous traps use the base of `mtvec` in either supported vector
mode. The pipeline discards younger work before its synchronous WB entry; the
bench samples the real stage-valid vector and requires `10000` at that entry.
The three older-work preparations exercise empty, ordinary and long-latency
preceding work, with both independently delayed memory ports.

CPU4 supports joint cold reset only. Individual surviving CPU/peripheral
transaction domains and uncancelled old-epoch responses are outside its
contract. Each real SoC reset simultaneously cancels the endpoint transaction
and reloads the immutable firmware image; no dirty-memory persistence across
cold reset is claimed. The separate fabric tests preserve backing bytes already
written and verify that reset does not repeat a canceled transaction.

These tests establish the named finite interaction products. Broader inherited
regressions and stage/formal graduation gates remain open in the ledger.

## Reproduce or recheck

Fresh execution requires the repository's pinned Verilator toolchain and C++20:

```sh
python3 tools/cpu04-06-backlog3.py run --cpu 4 --verilator /path/to/verilator --jobs 1
python3 tools/cpu04-06-backlog3.py record --cpu 4
```

`record` is permitted only after all raw campaigns validate. It writes the
source-bound aggregate and binds the original requirement rows. Rechecking
committed evidence does not need a simulator, original build tree, solver or
installed UVM library:

```sh
python3 tools/cpu04-06-backlog3.py check --cpu 4
python3 tools/cpu04-06-backlog3.py self-test
```

Build receipts bind the exact compiled source lists, top, compiler/link options,
pre-build input fingerprints, successful exits, log hashes and executable hash.
Each run repeats its command and executable hash in the raw log. The checker
reparses exact cells and exact negative assertions, checks every raw artifact,
and verifies the entire per-row interaction mapping. Self-tests reject missing,
duplicated or invented cells, absent success markers, errors hidden in positives,
stale runner inputs, substituted commands/binaries and unrelated negative exits.
