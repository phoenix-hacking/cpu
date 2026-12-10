# CPU15 architectural speculation policy

`cpu15_closure_core` is an additive CPU15 integration of the existing runahead
core with architectural machine policy. The source bodies of the prior three
waves are unchanged. Its backend and prediction-control derivatives carry the
current 16-bit trust domain into the full prediction owner and into committed
training. The physical last-value table still compares the complete PC and
domain tags even when their placement hashes collide.

## Machine CSR interface

These implementation-defined CSRs use the custom machine CSR range. They are
accessible only in M mode; reads or writes from S/U mode raise illegal
instruction. The ordinary service applies CSRRW/CSRRS/CSRRC and their immediate
forms. A CSRRS/CSRRC with a zero source remains a read, as in the inherited core.

| CSR | Name | Contents | Access |
| --- | --- | --- | --- |
| `0x7c0` | `mvaluectl` | bit 0: permit value prediction; bit 1: permit runahead | Machine read/write, remaining bits read zero |
| `0x7c1` | `mvaluedomain` | bits 15:0: software-managed trust-domain identity | Machine read/write, remaining bits read zero |
| `0x7c2` | `mvaluepredictions` | Accepted value-prediction allocations | Machine read-only |
| `0x7c3` | `mvaluevalidations` | Accepted actual-value validations | Machine read-only |
| `0x7c4` | `mvaluemismatches` | Actual-value mismatches/faults | Machine read-only |
| `0x7c5` | `mvaluereplays` | Accepted value-prediction replays | Machine read-only |
| `0x7c6` | `mvalueuses` | Actual predicted operand captures | Machine read-only |
| `0x7c7` | `mrunaheadentries` | Accepted runahead entries | Machine read-only |
| `0x7c8` | `mrunaheadrestores` | Accepted architectural checkpoint restorations | Machine read-only |
| `0x7c9` | `mrunaheadpseudo` | Pseudo-retirement events | Machine read-only |
| `0x7ca` | `mrunaheadfills` | Accepted coherent exploratory cache fills | Machine read-only |
| `0x7cb` | `mrunaheaddrops` | Rejected exploratory cache fills | Machine read-only |
| `0x7cc` | `mvaluematches` | Matching actual-value validations | Machine read-only |
| `0x7cd` | `mvaluetrains` | Accepted committed training events | Machine read-only |

Counter writes trap even though these addresses are in a custom CSR range.
Counter reads sample at serial issue, as do the inherited architectural CSR
reads. Their values are observations, not completion certificates. In particular,
accepted fills do not necessarily become useful demands, and pseudo-retirement
never increments architectural `minstret`.

Cold and warm core reset set `mvaluedomain=0`, `mvaluectl=3`, and reset the
underlying event counters. Existing external mechanism-enable inputs remain
upper bounds: setting a CSR bit cannot override a low external enable. Runahead
retains the existing checked bare-machine, no-PMP, single-hart admission scope;
policy enable does not weaken that scope.

## Commit and ownership boundary

The policy CSR wrapper receives the real service's oldest-instruction commit
and privilege state. An issued but uncommitted write has no policy effect.
An illegal write or a coincident precise trap has no policy effect. Every
accepted write to either policy CSR, including a same-value write, flushes
predictor state on that edge. Thus software can explicitly sanitize a domain
without changing its number. The inherited serializing CSR redirect discards
younger speculative work before normal dispatch resumes.

The active domain is supplied both to predictor lookup ownership and to
training from genuinely retired loads. Prediction validation and pending
transport owners remain fully qualified by epoch, hart, token, generation,
domain and physical destination as applicable. In the adapter, ordinary core
service owners have `generation = ~token`, while exploratory owners must have
`generation = token`. A bit vector never equals its complement, so these two
owner namespaces are disjoint for every domain, physical register index and
serial value. Neither `domain=0xffff` nor `physical=0xff` is relied on as a
reserved ownership separator. A policy operation cannot retire
ahead of an older unresolved prediction. Runahead restores its architectural
checkpoint before normal CSR execution can resume. The policy extension does
not reinterpret late canceled memory returns as predictions in a new domain.

The existing service also flushes prediction history on other serial context
changes. A plain data `FENCE` preserves learned values, matching the preceding
wave's contract. These conservative flushes may reduce prediction coverage;
no performance improvement is inferred from this implementation.

## Parameters and reuse

`VP_ENTRIES` defaults to 16 and must be a positive power of two. `VP_THRESHOLD`
defaults to 2 and supports 1 through 3 with the existing 2-bit confidence field.
The predictor's existing assertions reject unsupported combinations. Supported
core widths and runahead memory/provider contracts remain those of the
underlying core.

The additive files are `cpu15_closure_core`, `cpu15_closure_backend`,
`cpu15_closure_prediction_control`, `cpu15_closure_service`,
`cpu15_closure_adapter` and `cpu15_policy_csr`. The first five are explicit CPU15-local derivatives; all
other modules resolve to the prior qualified source set. The new source set and
its tests require their own execution receipts. Prior archives establish only
their original sources and declared scopes.

## Evidence boundary

The focused component test checks commit-only policy changes, all four enable
states, same-value sanitation, colliding same-PC domain lookups, independent
committed training, all 12 PMU mappings, read-only enforcement, S/U access denial,
trap priority, reset and absence of aliasing into inherited CSR state. The
focused core test executes real fetched machine CSR instructions and repeated
same-PC loads, compares true retirement to an independent ISA/CSR model, checks
accepted speculative owners and training against committed-domain histories,
and authorizes every coherent store from the sequential model. A true head
load is held for 300 cycles with the external runahead input high and the
architectural runahead policy disabled, testing suppression beyond the normal
admission age.

Domain-tag matching and flushing prevent forbidden predictor-table reuse under
this explicit policy. Shared caches and memory retain their documented coherent
state across a domain switch. This is not a whole-core timing-noninterference
proof or an assertion that cache timing side effects disappear on rollback.
