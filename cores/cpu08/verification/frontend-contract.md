# Shared RV64 frontend and execution contract

CPU8, CPU9 and CPU10 execute instructions through the same frontend and
execution units. Each core wrapper instantiates its own scheduling backend;
CPU8 has no dependency on the CPU9 or CPU10 backend. Sharing the frontend keeps
instruction semantics, privilege, translation and external memory behavior
constant while the lessons change dependency tracking and register storage.

## Instruction flow

`cpu08_frontend` fetches actual RISC-V bytes, expands C instructions through
`rv64c_decode`, and builds operand descriptions in `cpu08_decode`. A four-entry
FIFO presents an ordered prefix of up to two instructions to the backend. It
can refill one decoded instruction per cycle and dispatch two buffered
instructions together. This is a two-wide dispatch interface, not a sustained
two-instruction-per-cycle fetch/decode engine. An isolated control instruction,
fault or context barrier need not wait for a second FIFO entry.

A fetched 64-bit word can supply several instructions. Whole-word fetches are
used only when PMP permits the whole word. Otherwise the frontend requests a
permitted halfword. A 32-bit instruction starting at byte offset six assembles
its second half from a separate translation and access. Faults on either half
retain the instruction PC and the failing virtual address.

All accepted or held physical requests have one owner and a transaction ID.
A branch redirect advances the fetch epoch and discards queued decoded work.
An old accepted transaction is still drained; its epoch prevents its data from
installing a fetch word or instruction on the new path. Request-valid and
payload stability are asserted under backpressure.

## Execution and scheduling boundary

The [backend interface](backend-interface.md) defines lifetime tokens, source
operands, issue acceptance, result acceptance and retirement. Five unit slots
are visible to every backend:

| Slot | Implementation | Result lifetime |
| --- | --- | --- |
| ALU0 | CPU5 RV64 integer/control execute function with a result register | Holds its token and payload until accepted |
| ALU1 | A second independent integer/control execute unit | Holds independently of ALU0 |
| MDU | `cpu08_muldiv`, iterative shift/add multiplication and restoring division | 32 or 64 arithmetic rounds, with explicit zero-divisor handling |
| FP | CPU5 bit-vector floating-point execute unit plus a result register | Keeps flags and result with the allocating instruction |
| Serial | Head-only memory, CSR and system service | Retains its owner through result acceptance and retirement |

The MDU implements all RV64 M and word forms, including MULH/MULHSU/MULHU,
signed division, unsigned division, remainder, sign extension, zero divisors
and signed overflow. The word encodings of the three high-product operations
are illegal. The implementation does not use synthesizable divide or remainder
operators hidden behind a latency counter; division advances a restoring
partial remainder on each round.

The FP unit is a buffered combinational educational implementation, not a
pipelined production floating-point datapath. Similarly, an ALU result must
drain before that same unit accepts another operation. Two ALUs can execute
concurrently, but the backend accepts only one result each cycle and losing
units retain their results.

Ordinary branch recovery does not reset execution units. A killed long-latency
operation may finish later with its original token. The backend must consume
and reject that stale result without changing a newly allocated instruction.
This is why a queue slot index alone cannot identify an operation.

## Memory, privilege and precise state

Memory operations issue only when the backend has made the instruction the
oldest serial owner. Loads, stores, LR/SC and AMOs cannot pass older
instructions. A younger independent arithmetic instruction can nevertheless
execute while this oldest memory owner waits for a response. The frontend has
one shared blocking physical port for fetch, translation and data service, so
such overlap relies on instructions already buffered or allocated.

There is no speculative load queue, store buffer, memory-dependence predictor,
or memory replay mechanism in this platform. These later curriculum features
must change the memory contract explicitly. The current conservative memory
service preserves the inherited CPU5 interface and CPU6 fabric ordering.

The CPU5 CSR, Sv39 walker/TLB and PMP modules are reused unchanged. CSR,
FENCE/FENCE.I, SFENCE.VMA and return instructions stop younger frontend context
capture until the serial instruction commits. This prevents a younger uop
from capturing an obsolete privilege mode or floating-point rounding mode.
Context transitions conservatively invalidate translation/fetch state and
clear reservations according to the inherited platform policy.

CSR writes, returns, FP accrued flags and FP dirty state apply at retirement.
The two accepted retirement lanes contribute separately to `minstret`, and
their floating-point flags are ORed before updating the accrued flags. A trap
or serial instruction retires alone. The frontend supplies the CSR-derived
trap destination to the external retirement trace, including delegated traps.
Interrupt events carry architectural cause bit 63.

When an enabled interrupt becomes pending, dispatch stops and undispatched
instructions are discarded. Already allocated instructions drain; then one
interrupt event is inserted at the precise committed PC. WFI stops fetching
until the inherited wake condition. Interrupts therefore need not preempt an
in-flight divide; they are accepted at an architectural boundary.

## Predictor lifetime

The CPU7 tagged BTB, saturating direction counters, optional gshare history and
return stack remain available. There is one outstanding predictor checkpoint.
While it is occupied, additional control instructions use fall-through and
can still execute; they are not independently predicted or trained.

A predicted branch is associated with its exact position in the decoded FIFO,
then its backend lifetime token. Its distance from the retirement head counts
accepted older retirements. PC equality is only a consistency assertion:
concurrent loop iterations at the same PC must never exchange prediction
ownership. Accepted execution supplies the actual outcome, and only that
instruction's retirement trains the predictor. An older redirect or discarded
unallocated prediction cancels the context. A same-branch redirect preserves
its context until retirement. Trap and context changes invalidate predictor
state conservatively.

This policy preserves precise training for tracked predictions. It does not
provide a multi-branch checkpoint stack, a decoupled fetch target queue or a
modern high-bandwidth predictor.

## Integration and reset

`cpu08_core`, `cpu09_core` and `cpu10_core` each connect one backend to the shared
frontend. External retirement outputs are registered accepted events for the
existing post-edge checkers. Backend combinational retirement events are used
internally to apply CSR state at the same architectural edge.

`cpu08_smp`, `cpu09_smp` and `cpu10_smp` instantiate two corresponding cores and
the unchanged CPU6 MSI fabric. Each has per-hart predictor controls, retirement
backpressure and two retirement trace lanes. The fabric preserves its private
unified L1s, shared L2, MSIP, uncached DMA window and quiesce protocol. The
`reservation_clear_o` observation port supports the independent reservation
ledger without binding the testbench to an implementation hierarchy.

A cold reset is a joint cancellation boundary for the backend, execution units
and memory peer. An ordinary redirect is not a reset. A running hart requires
successful fabric quiescence before its local reset, as asserted in each SMP
wrapper. The wrappers tie the standalone backend `flush_i` low; they use
architectural recovery instead. An external user of the standalone backend
may assert full flush only when no head serial operation has already been
accepted by an external service. Flushing alone cannot retract an accepted
store or CSR side effect.

## Direct verification

The common tests select their actual core with `STAGE=8`, `9` or `10`.

| Testbench | Independent checks | Completion marker |
| --- | --- | --- |
| `cpu08_inherited_tb` | CPU5's 23 real instruction programs, both retirement lanes, memory traffic and FP vectors | `CPU08_INHERITED_PASS` |
| `cpu08_smp_inherited_tb` | CPU6's real two-hart M/S/U/Sv39 software, atomics, coherent byte ledger, remote mapping/code updates and IPI | `CPU08_SMP_INHERITED_PASS` |
| `cpu08_execute_unit_tb` | Wide SV arithmetic oracle, corner Cartesian products, random M operands, illegal word forms, request/result backpressure and reset cancellation | `CPU08_EXECUTE_PASS` |

The SMP ledger orders memory transactions at the coherence acceptance point.
It then requires each hart's retired memory event to own its accepted serial
transaction. Different harts can retire their already ordered transactions on
different later cycles; global retirement time is not substituted for the
fabric's memory order.

The direct suites complement the scheduling-specific backend and UVM tests.
They establish executable architectural inheritance and arithmetic correctness;
they are not a Linux boot result, exhaustive ISA conformance, formal liveness
proof, physical timing closure or a claim of production performance.
