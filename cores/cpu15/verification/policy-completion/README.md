# Retired CPU15 privileged speculation policy

This campaign qualifies the new `cpu15_policy_core` derivative, with seven new production sources under `rtl/policy_integrated`. The older `cpu15_runahead_core`, its source hashes, and its certificates remain unchanged. Preserved certificates provide provenance for shared dependencies; they do not substitute for execution of this derivative. CPU15 graduation and full verification closure remain open.

## Finite execution product

The control fixture fetches real RV64 programs through the actual frontend, decoder, backend, serialized service, coherent memory system and retirement interface. It does not drive private CSR registers or replace production prediction logic. Every retired instruction is checked against the separately maintained architectural model in `cpu15_policy_ref_pkg.sv`. That package derives from the frozen CPU05 reference but adds its own CSR semantics: modulo4 and modulo4096 implement the documented WARL fields independently of the RTL bit slices.

Ten cold program profiles execute on a six-wide, sixteen-entry policy core:

| Profile | Architectural and mechanism observations |
|---|---|
| 0 | All six CSR forms; x0 read suppression; zero-source write suppression; a nonzero register containing zero still writes; WARL masks; twelve cycles of real retirement backpressure with unchanged policy until retirement. |
| 1 | Labels1,16,1 with identical load PC and colliding folded predictor placement; each domain starts cold and obtains a real trained prediction and consumer. |
| 2 | Software value prediction enabled, disabled and reenabled through retired CSR writes; disabled loads do not train; reenabling requires new history. |
| 3–6 | Actual MRET to U or S with PMP configured, then illegal custom CSR read or write, machine trap handler and policy readback. Denied instructions have no policy write event or state effect. |
| 7 | MPRV effective user-data privilege followed by ordinary machine-data privilege; owner identity and training follow the independent architectural privilege state. |
| 8 | The exact profile2 program under an external value-prediction hard cap; every retirement record matches profile2. |
| 9 | A software label written with all ones reads as4095 and uses a non-sentinel domain with real training/prediction. |

Before and after each clock edge the checker compares public policy state to its sequential architectural reference. Each policy write event must correspond to exactly one legal machine-mode CSR retirement with no live prediction or training on that edge. A separate committed-load history checks lookup validity, confidence, predicted value, admission owner, real consumer owner and value, and retirement-bound training. Every retired serial/context instruction clears that history; plain FENCE retains it. Coherent physical stores require independent next-instruction authorization.

The [runahead fixture](runahead/README.md) adds three real software-policy executions: software-disabled RA, software-enabled RA, and an external hard cap. It checks complete committed state, policy write retirement, a nonzero-domain checkpoint owner, actual read-only exploration, exact restore, fresh trigger retry, physical ownership and enabled/hard-cap architectural trace equality. Its inherited independent shadow and provider remain byte-identical to their recorded origins.

Both fixtures run native seeds1 and42. The testbenches define26+10 ordinary covergroup bins and3+2 illegal defaults, with identities independently enumerated in the inventory files before acceptance. Every ordinary bin must be hit and every illegal bin must remain zero. Strict production RTL lint elaborates both supported widths4 and6 without warning waivers; only width6 receives native functional credit here.

## Required fault detection and evidence

Two real compiled RTL changes must fail an independent fixture check: allowing policy state to change at CSR offer instead of retirement, and replacing the actual committed-training domain with zero. A negative must execute with the declared seed and fail at the exact expected checker in the bound fixture, with no unrelated native error or positive completion. It earns no functional coverage.

`prepare.py` assembles explicit source, case and bin contracts. `run.py` checks frozen source origins, all seven production files, loaded helper identities, compiler/runtime fingerprints, strict lint commands, exact compilation recipes, binary hashes, run commands, complete per-case outcomes, real native coverage databases and exact archive membership. Revalidation extracts the publication archive and re-derives the certificate from its artifacts; it requires neither build outputs nor installed compiler tools.

Run from the repository root:

```sh
python3 cores/cpu15/verification/policy-completion/prepare.py --check
python3 cores/cpu15/verification/policy-completion/run.py run --jobs 1
python3 cores/cpu15/verification/policy-completion/run.py validate
python3 cores/cpu15/verification/policy-completion/test_runner.py
python3 cores/cpu15/verification/policy-completion/test_archive.py
```

The parser and archive controls intentionally corrupt copies of evidence and earn no RTL credit. `evidence.json` and `evidence-run.zip`, once present and accepted by `validate`, are the authoritative finite results. No standalone acceptance result should be inferred from this plan or from an incomplete pilot directory.

## Remaining limits

External enable pins are stable per execution; software changes policy through real retired instructions. Reset retains the production core's reset semantics but this campaign does not repeat the full older-core warm-reset matrix on the new derivative. Width4 is linted, not functionally simulated here. This finite suite does not close the full original UVM plan, inherited software products, multi-domain lifetime product, exhaustive recovery races, or performance/area/power qualification. Runahead retains its documented M-mode, bare-translation, no-PMP, MPRV-clear admission envelope.
