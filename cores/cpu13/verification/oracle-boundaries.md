# CPU13 independent verification boundaries

The normative CPU13 requirements remain in `requirements.json` and
`../verification.md`. This document describes what each checker observes and
what its evidence can establish. A unit event, a full-core retirement, and a
reduced symbolic proof are distinct forms of evidence. None substitutes for
the complete inherited CPU13 core campaign.

## Architectural representation

The implemented fusion pattern is canonical LUI followed by canonical ADDI,
with the same nonzero integer destination and second source, contiguous
original PCs, and ordinary fallthrough prediction. The two original encodings
may each be 16 or 32 bits. The backend retains two ROB owners and two physical
destinations. One accepted execution request produces the LUI intermediate
value and the dependent ADDI final value as separate completions. Two
architectural retirement records remain required.

The decoded-operation cache stores complete aligned groups. Its lookup occurs
after current instruction-byte authorization. Cache hits compare current
original bytes, PCs, lengths and the complete group-valid mask in addition to
the decode/protection context. A hit bypasses decoding; it does not grant
instruction-fetch permission. Physical registers and dynamic producer tokens
are absent from its payload type.

Partial-hit merging and compaction are disabled. CPU13-V008's conditional
feature is therefore inapplicable. Exact full-mask lookup, different-entry
PCs, fragmented groups, accepted prefixes, replacement and unique delivery
remain mandatory and are checked under V003, V006 and V007. There is no claim
that disabled merging or packing has been proved correct.

## Matcher and execution checker

`cpu13_fusion_tb.sv` constructs architectural raw encodings and uses a separate
ordinary decoder to present canonical records. The eligibility expectation
comes from the constructed encoding class and documented legality, not from
`lui_addi_pair` or another CPU13 matcher helper. It crosses every destination
number, all four original-length geometries, immediate extrema, encodable
near-match aliases/opcodes, fusion enable and retirement-step control.

C.ADDI has one shared rd/rs1 encoding field. A source-only or destination-only
alias change cannot be encoded in its compressed form. Those precise cells
have causal exclusions in `matrix-domains.json`; both-fields-changed and exact
aliases remain in the compressed near-match product. C.LUI x0, x2 and illegal
forms are rejection cases, not assumed legal fusion inputs.

The execution checker captures only actual request handshakes. It independently
sign-extends the raw LUI immediate before shifting and sign-extends the ADDI
immediate before addition. Each accepted request creates two result obligations
with distinct tokens and original next PCs. Every bit of each valid completion
is compared. Independent backpressure can consume either completion first;
held completions, competing requests and reset cancellation are checked.
This transport test does not establish architectural retirement ordering.

`cpu13_fusion_backend_tb.sv` supplies that architectural boundary check against
the actual CPU13 backend. Its retirement matrix observes both original
boundaries, both fusion modes, x0/nonzero destinations and independent immediate
signs. Late single-step is asserted after an eligible pair has already been
accepted. The full-core checker additionally verifies each resulting retirement
against the independent RV64 interpreter.

The `single_step_i` input is a verification/retirement control that disables new
fusion and limits retirement to one original instruction per cycle. These tests
do not claim an implementation of the RISC-V external debug module or DCSR.

## Decoded-cache checker

`cpu13_opcache_tb.sv` maintains an accepted-input reference ledger. Its key is
built directly from current architectural inputs. Expected resident contents,
pending fill ownership, code generation, replacement selection, source changes
and counters never read DUT tag arrays, templates or pending-state registers.
The checker compares all public event fields, including capture identity, FTQ
owner, frontend/code epochs, original instruction fields, context and way.

Every valid selected decode is compared to a separate fresh `cpu08_decode`
instance using the same current raw bytes and CSR inputs. This proves cache-hit
equivalence to the established ordinary decoding path. It is not an independent
proof of the entire RISC-V decoder; the full-core ISA reference and inherited
decoder suites check architectural decoding separately.

The ledger advances delivery only for an actual nonzero `consume_i` prefix.
Held lookups cannot create delivery, ownership or fill credit. It checks fresh
and cached source transitions, pending fill simultaneous with lookup,
redirect cancellation, all valid group sizes, branches at every valid slot,
mixed instruction lengths, both replacement ways, and both the new and surviving
payload after replacement. Occupancy, valid slots and fragmented slots come
from the independent resident set.

The unit exercises SATP root and ASID, privilege, FS, every PMP configuration
and address field, and FRM. FRM is deliberately dynamic: an isolated change can
retain a hit but must return the new rounding mode. A supplied instruction-fetch
fault prevents cache reuse. Such supplied fault inputs check the cache's
authorization contract; actual page-table walking, homonyms/synonyms and
execute-permission enforcement require the integrated context fixture.

Code tests install an old representation, synchronize through the cache flush
input, change bytes and original length, and require fresh semantics. They
also invalidate a pending fill before its install edge and check the precise
rejection owner/reason. Architectural SW/FENCE.I execution is checked separately
by the full-core fixture.

## Actual full-core four-mode comparison

`cpu13_ablation_tb.sv` instantiates `cpu13_core`, its coherent L2 transport and
the independent `rv64_model`. Each positive seed runs 160 cases: ten workloads,
all four fusion/cache modes, ordinary/one-original-per-cycle retirement, and
external memory delays zero/seven. The explicit warmed-working-set configuration
uses 16 decoded-cache sets and four ways; inherited campaigns retain the default
configuration. Reported metrics identify this capacity. Workloads cover hot pairs, all compressed
pair geometries, direct JAL and MRET entry into the second member, illegal first
and second instructions, two forms of synchronized code modification, seeded
integer/memory operand versions, and the inherited floating-point corpus.

Every retirement is checked against the interpreter. A complete baseline
retirement sequence is retained for each workload and compared exactly against
every other mode/timing/step configuration. Final comparisons include all 32
integer and floating-point registers, exposed CSR state, and both directions
of the architectural memory byte map. Only `mcycle` is normalized because these
experiments intentionally vary timing. `minstret`, privilege, trap state,
rounding/flags, PMP and translation state are compared without normalization.

Side-effecting memory requests are authorized by previewing the next independent
instruction. Returned read bytes, writes, atomic ownership and final memory are
checked separately from retirement. This is actual core execution rather than
a cache-only model or a wrapper around a previous CPU core.

Cache provenance follows the actual enqueue prefix through an independent FIFO
ledger, then the public frontend dispatch token, then the actual retirement
token. Consequently `CPU13_ENTRY_BOUNDARY` reports the source used by the
retiring instruction, rather than an unrelated nearby cache hit.

There is a causal exception-return restriction: the inherited service asserts
`invalidate_o` for every serializing retirement, including MRET/SRET. The
immediate return target therefore cannot reuse a resident decoded entry.
The MRET second-entry program requires a fresh source and the new architectural
x5 operand after a pair had previously executed. Direct JAL entry can retain
decoded state. This conservative invalidation policy must not be described as
a missing MRET-hit test or as observed hit behavior.

## Counter meanings

`architectural_instructions` is the actual independently checked `minstret` for
these programs; it excludes the terminal exception record. `retirement_records`
includes that exception record. These are never exchanged as an IPC denominator.

`fused_executions` counts actual accepted fused requests. Each represents two
original instructions, which may later retire or be squashed. It is checked
against the executor and backend counters. `ordinary_execution_requests` counts accepted ordinary backend requests and
`memory_execution_requests` counts actual LSQ execution events. Their sum with
`fused_executions` is `execution_requests`; original issued-operation accounting
independently requires two originals for each fused request and one for each
ordinary or memory request. Allocated original operations are reported separately. Decode delivery
counters count accepted original operations, including speculative work that
may later be discarded. Fresh/hit delivery totals are checked against actual
cache events. Active decoder cycles/lanes, source switches, explicit switch
bubbles, occupancy, fragmentation, fills and rejects remain separate metrics.
No whole-core energy, area or throughput benefit follows solely from a hit rate.

## Checker sensitivity experiments

The cache negative uses the same positive binary with
`+OPCACHE_STALE_NEGATIVE`. After a real old fill, synchronization and changed
instruction bytes, it substitutes a stale hit/payload in the sampled observation.
The DUT and expected ledger are unchanged. The required failure is
`CPU13_OPCACHE_STALE_CODE`; an unrelated assertion or a missing positive control
does not count as checker sensitivity.

The retirement-count negative uses the actual full-core ablation binary with
`+FUSED_RETIRED_NEGATIVE`. It waits for a real fused execution acceptance and
subtracts one from the sampled architectural instruction count. The expected
interpreter and DUT remain unchanged. The required failure is
`CPU13_FUSED_RETIRED_COUNT`. Thus a fused pair accounted as one architectural
instruction is rejected at the actual exposed CSR boundary.

## Reduced formal review

The matcher/executor harness uses arbitrary immediate values, destinations,
send/ready signals, enables and step state; its four elaborations cover the four
original-length geometries. Its eligibility assertion prevents acceptance
gating from making the execution proof vacuous. Mandatory covers require a
valid acceptance, rejected near match, both completions held, both independent
completion orders and reuse. Its expected arithmetic does not call a CPU13
helper.

The backend harness is deliberately reduced to two ROB entries, two spare
integer registers, one ordinary 32-bit pair, and an optional inclusive replay
at either member. Independent obligations check ownership, values, order,
committed architectural state and stale completion handling. It does not prove
an unbounded allocator, all capacities, arbitrary instruction streams or physical
register reuse; simulation and inherited campaigns cover those domains.

The cache harness is one set/one way with two arbitrary original encodings,
an explicit stable-originals assumption and a bounded scheduled sequence of
acceptance, stalls, replacements and each invalidation type. Current FRM remains
arbitrary. Its event and lifetime ledger is independent of DUT state. This proves
fresh-decoder equivalence and unique accepted delivery/obsolete installation
rejection within that declared reduced domain. It is not a whole-core coherence,
virtual-memory or arbitrary-reset proof. Final qualification must preserve actual
proof bounds, solver results, reached covers and source hashes.

## Finite-domain qualification

`matrix-domains.json` records named Cartesian groups, causal exclusions and
their precise checker boundary. A witness is emitted only after the checks for
that actual scenario have executed. Each declared positive run must cover every
required cell independently; cells are not unioned across seeds to hide a hole.
The integrated context fixture adds its own complete groups. All original
requirement strings remain unchanged, and supplemental unit groups cannot
silently close an omitted architectural interaction.
