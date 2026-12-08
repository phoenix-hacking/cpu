# CPU14 wave-one validation report

## Status and scope

**Wave one of three is complete.** The [published source-bound certificate](evidence/wave1.json) records **18 positive executions and five exact checker negatives across nine native build tiers**, together with eight passing strict RTL lint profiles. All 23 declared executions reached their required outcomes. The [execution archive](evidence/wave1-run.zip) preserves their logs and provenance receipts.

CPU14 remains an in-progress stage. Its original fourteen scenario requirements and graduation requirement are all open: **0 checked, 15 open, 0 inapplicable**. Wave one is the first of three engineering milestones, not one third of verification closure. The original [verification plan](../verification.md) and [requirement ledger](requirements.json) retain their complete obligations.

The frozen [implementation contract](contract.md), [interfaces](interface.md) and [wave plan](../wave-plan.md) distinguish the actual central core from standalone future delivery components.

## Implemented foundation

The CPU14-local central backend defaults to six rename/retirement lanes, sixteen ROB entries and separate 48-entry integer and FP physical register files. Ordered accepted prefixes, younger-lane alias visibility, token-qualified physical lifetimes, precise retirement, recovery and all six predictor-training lanes retain their inherited contracts. The core also supports a four-lane reference configuration.

The frontend still decodes or retrieves at most four instructions per producer group and buffers them in a sixteen-entry FIFO. The actual core retains five execution request ports, including two ALUs, and one accepted completion per cycle across its ordinary, memory and fused completion inputs. It reads the centralized PRFs directly. CPU13 fusion/cache controls and CPU11 memory/cache/service modules remain available without increasing their execution capacity.

Separate leaf RTL implements per-bank read arbitration, partial three-source operand collection and retained per-output-port writeback queues. Leaf tests exercise those interfaces directly. Passing them cannot establish a banked or clustered core, replicated PRF correctness, remote transfer timing, deterministic wakeup promises, or increased memory throughput.

## Independent verification boundaries

| Test target | Independent oracle / observation | Deliberate limit |
| --- | --- | --- |
| Six-wide backend | Opaque producer values and an independent version/lifetime ledger observe allocation, issue, completion, retirement, fault and recovery boundaries. | A backend protocol test is not an ISA execution proof or a clustered scheduling test. |
| Actual CPU14 core | The inherited independent `cpu05_ref_pkg` interpreter and byte-memory model compare architectural retirement and visible memory behavior. The fixture varies fusion/cache controls and retirement backpressure. | This finite integer/load/store/branch smoke does not qualify FP arithmetic, privileged execution, coherence, interrupts or the full inherited ISA campaign. |
| Bank arbitration and collector | A source/value/generation model checks bank capacity, retained losers, partial capture, bypass use, consumer ownership, squash and reuse. | Responses are sampled only with a current matching grant; no arbitrary delayed read response or remote transport is modeled. |
| Staged writeback | A retained-result ledger checks accepted producers, stable blocked outputs, generation/age rejection, duplicate suppression and durable-write/busy-clear coincidence. | The caller owns real PRF storage, namespace mapping and busy-state integration. |
| Checker negatives | Named injected observation faults target the independent owner/source/busy-clear checkers. | The runner must verify the intended failure identifier and absence of a positive completion marker; any failure is not sufficient. |

CPU1–CPU13 sources are reused without modification. Their previous evidence remains associated with their original stages. This first-wave smoke is not a claim that every inherited campaign has been rerun on CPU14.

## Execution and provenance

The source manifest is [sources.json](sources.json). The canonical driver is `tools/cpu14-wave1.py`; `tools/test-cpu14-wave1.py` checks its acceptance and rejection rules. The driver binds actual compiler commands, tool identity, native binary identity, ordered source inputs, logs, exit status, checker markers and recorded observations. Cached binaries are acceptable only when their recorded inputs and binary hashes match the current sources and tools.

### Executed campaign

The final manifest's nine native build tiers, eight strict RTL lint profiles and all 23 declared executions passed their acceptance rules. Positive runs used seeds 1 and 42.

| Group | Executed configurations | Positive runs | Exact checker negatives |
| --- | --- | ---: | ---: |
| Backend | Width 6 with 48/48 physical registers; width 6 with 40/40; width 4 with 40/40; all use ROB16 | 6 | 2 |
| Actual core | Widths 6 and 4, each with default ROB/PRF/cache geometry | 4 | 1 |
| Standalone delivery | Bank/read-ports-per-bank/write-port profiles 1/1/1, 2/1/2, 4/1/1 and 4/2/2 | 8 | 2 |
| Total | Nine tiers, two positive seeds per tier | 18 | 5 |

Every positive core run completed eight feature/backpressure cases with 210 retirement records per case, 1,680 records per run and four observed initial-pressure releases. Each case includes one terminal EBREAK trap record: 210 records correspond to 209 non-trap architectural instructions. The four core runs checked **6,720 retirement records, including 32 terminal traps**, or 6,688 non-trap architectural instructions. These counts are not IPC measurements.

The [finite domain specification](wave1-domains.json) defines stimulus axes, selected configurations, degenerate labels and the meaning of monitor counters. Its original CPU14 interaction obligations remain open beyond this finite first-wave domain.

### Actual-core observations

These are observations from the actual core's allocation, retirement, fused-request and accepted decoded-cache boundaries. Each row represents one complete eight-case run.

| Core width | Seed | Retirement records | Full-width allocation bursts | Full-width retirement bursts | Fused requests | Cache-hit operations | Initial-pressure releases |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 6 | 1 | 1,680 | 12 | 112 | 52 | 98 | 4 |
| 6 | 42 | 1,680 | 12 | 112 | 52 | 98 | 4 |
| 4 | 1 | 1,680 | 192 | 220 | 52 | 98 | 4 |
| 4 | 42 | 1,680 | 192 | 220 | 52 | 98 | 4 |

All sixteen stalled cases observed a full sixteen-entry ROB and sixteen queued operations at cycle 256 before releasing retirement. Every stalled case then observed actual configured-width allocation and retirement. Each run also checked 96 visible stores, 112 load retirement records, 200 branch retirement records, eight final CSR states and seven bit-exact feature/backpressure trace comparisons against its baseline. The four- and six-lane modes each pass the same independent architectural program; these burst counts do not establish a sustained six-instruction issue rate or a cross-mode performance advantage.

### Backend and standalone component observations

The six backend runs performed **10,042,522 independent monitor checks**. They observed every accepted prefix length from zero through the configured width, every fault lane, physical-register shortages in both namespaces, held requests, late stale responses, inclusive replay and recovery priority cases. These directed observations do not complete the original full cross of aliases, shortages, widths and fault positions.

The eight standalone delivery runs performed **13,896,433 independent monitor checks**, for a combined backend/component total of **23,938,955**. Each delivery run executed 1,152 collector stimulus-label combinations and 36 writeback stimulus-label combinations: 9,216 and 288 respectively across eight runs. The four parameter profiles are selected configurations, not a full cross of all bank/read/write counts. With one bank, the same/spread labels have identical bank behavior; with one write port, all/rotating readiness labels coincide. Repeated labels and seeds must not be interpreted as unique hardware states or stage coverage closure.

The component counters describe independently observed transfers, retained values, waits and ownership checks. Some counters count consumer-cycle or producer-cycle observations. They do not reconcile all RTL debug counters, establish actual PRF integration, or measure silicon energy, area or timing.

### Exact checker negatives

All five negative experiments exited with the required failure code, identified the intended checker and emitted no positive completion marker.

| Injected observation fault | Required observed failure identifier |
| --- | --- |
| Physical lifetime | `CPU14_BACKEND_LIFETIME` |
| Recovery ownership leakage | `CPU14_BACKEND_RECOVERY_LEAK` |
| Architectural result value | `CPU14_ARCH_MISMATCH` |
| Lost captured operand value | `CPU14_OPERAND_VALUE` |
| Busy clear before durable acceptance | `CPU14_EARLY_BUSY_CLEAR` |

These demonstrate detection by the independent checkers in their declared cases; they are not an exhaustive RTL mutation campaign.

### Published evidence and software checks

| Evidence item | Recorded result |
| --- | --- |
| Strict RTL lint | Eight profiles passed `--lint-only --assert -Wall` without warning waivers: two core widths, four collector bank/read-port profiles and two write-port profiles. |
| Native compilation | Nine source-bound build tiers passed using Verilator 5.054 and GNU C++ 14.2.0; exact commands and tool/binary hashes are retained. |
| Aggregate wave certificate | Pass; 47 bound source inputs, 18 positive runs and five exact negatives; `stage_graduation=open` and `verification_closure=not_claimed`. |
| Execution archive | 82 recorded files, 152,510 bytes; SHA-256 `677052b3d8f62af097c08e54a7e4d207fbc7821e07de10e4f5d18ca4f0f98b13`. |
| Evidence-driver regression | 31 software fixture/metadata tests passed. These test evidence acceptance/rejection and are not additional CPU executions. |
| Curriculum and requirement audit | Curriculum/link checks passed; original ledger remains 0 checked, 15 open, 0 inapplicable, with fourteen mandatory scenarios. |
| Independent report validation | The wave driver revalidated the published certificate, log/build identities and execution-archive bytes. |

The certificate and archive are the authoritative wave-one records. Preliminary development previews have been superseded by the canonical runs above.

### Reproduction commands

```sh
make lint CPU=14
make test CPU=14 JOBS=1
make unit-test CPU=14 JOBS=1
make wave1 CPU=14 JOBS=1
python3 tools/cpu14-wave1.py validate
python3 tools/coverage-audit.py --cpu 14 --validate-evidence
```

These commands use one native compiler worker to bound compile memory use; concurrent large core compilations exhausted the development host's memory. The `wave1` target publishes the finite wave report only after all declared checks succeed. It does not mark original requirements checked or grant full-stage graduation. `regress CPU=14` invokes the same wave target. UVM and native coverage targets remain explicitly deferred until their implementation and qualification are available.

## Review and fixture findings

### Same-edge writeback duplicate

Independent RTL review found that a duplicate producer completion arriving on the same edge as the original queued result's durable write could evade duplicate detection after the original entry had been removed from next-state queues. The writeback component now checks the identities of accepted outputs as well as retained queue entries.

The directed test checks queue occupancy immediately after that edge, before a later stale-owner discard could conceal an erroneous re-enqueue. It passed in all eight canonical component runs. The review did not change the central core's single-result path.

### Decoded-cache resident loop

The original longer memory loop was architecturally correct but produced no decoded-cache hits at the default four-set/two-way geometry. The inherited set function, `(pc >> 1) % SETS`, maps its repeated eight-byte-aligned group starts into one set, exceeding that set's two ways. Ordinary data stores do not cause frontend cache invalidation.

The fixture retains that memory loop and adds a twelve-iteration ADDI/BNE loop in one eight-byte word. Its possible four-slot decode candidate includes legal following instructions, so whole-group admission is not blocked by an illegal unused slot. This provides a cache-resident path while preserving the default geometry and the mandatory per-mode nonzero-hit check. No cache RTL or feature gate was relaxed.

### Establishing actual dispatch pressure

The first periodic 56-cycle retirement holds did not reliably build a six-operation dispatch backlog: the inherited full-FTQ escape condition can drain fetch-sized groups early. This was a stimulus issue. The FTQ has eight sixteen-byte regions, enough for 32 straight-line four-byte instructions, so a sixteen-entry ROB and a six-operation FIFO backlog fit without increasing hardware capacity.

Stalled cases now hold the external retirement handshake until at least cycle 256, an open eight-of-64-cycle release window, full ROB occupancy, and a public `decoded - dispatched` count of at least `WIDTH`. Before the first release, the straight-line prefix precedes any control recovery, making that counter difference the actual queued-operation count. Failure to reach this precondition by cycle 2,048 is a separate fatal check. After release, the eight-of-64 cadence continues. Every stalled case must still observe actual configured-width allocation and retirement; no internal state or output is forced.

## Open stage work

The original requirement ledger records specific unfinished work for every requirement. The main boundaries are:

- **V001:** finish the complete accepted-width, alias, resource exhaustion and every-fault-lane interaction product across qualified configurations; directed central tests alone do not close it.
- **V002–V006 and V008–V009:** integrate asymmetric ports/clusters, real banked or replicated PRF storage, operand collection, explicit local/remote delivery, steering fairness and readiness-promise cancellation/replay.
- **V007:** qualify the staged queue with the actual PRF/busy map and complete simultaneous completion, squash and reuse interactions.
- **V010–V012:** scale the complete address-generation pipeline and verify translation/LSQ/cache/MSHR bottlenecks, split-store timing, forwarding, coherence and unified same-cycle recovery.
- **V013–V014:** compare actual centralized/banked/clustered architectural traces and reconcile activity counters; complete reset/quiesce across partial collectors, remote transfers, queued results and coherent obligations.
- **G001:** execute all inherited-stage and stage-specific suites, original coverage goals, checker negatives and reduced actual-RTL formal obligations with stated bounds and fairness assumptions.

Wave two delivers that integrated hardware and its functional comparisons. Wave three closes the full qualification evidence and graduation gate. A final stage pass remains a finite curriculum result, without claims of ISA certification, unbounded whole-core proof or physical timing/area/power sign-off.
