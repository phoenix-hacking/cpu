# CPU15 cumulative inherited obligation inventory

**This is a read-only-derived obligation inventory, not an executable campaign or a graduation certificate.** It records the preserved CPU14 corpus and the mappings that must be made explicit for the policy core. No RTL is compiled or simulated, and no prior pass is relabeled as CPU15 execution. [S1] [S2]

## Exact corpus boundary

The 751 original CPU13 outcome contracts produce 2,419 canonical CPU14 outcomes: 2,290 positives and 129 intentional failures. An additional 32 adapter controls bring the declared total to **2,451 outcomes (2,290 positive, 161 intentional failures)** across 35 tiers. An outcome is one declared native run; it can execute multiple instruction programs or cells. [S1] [S2]

| Preserved processor path | Original contracts | Canonical outcomes | Positive | Intentional failures | Adapter controls |
| --- | ---: | ---: | ---: | ---: | ---: |
| `qualified_core` | 548 | 2192 | 2104 | 88 | 32 |
| `qualified_backend` | 8 | 32 | 24 | 8 | 0 |
| `unchanged_isolated_component` | 195 | 195 | 162 | 33 | 0 |

Each of centralized, banked, clustered and steered contains **556 canonical outcomes (532 positive, 24 intentional failures), plus eight adapter controls**. The 195 isolated outcomes (162 positive, 33 intentional failures) run once outside that profile replication. The manifest keeps each original program, feature setting, seed and exact/minimum gate. [S1]

The separate width supplement adds **16 outcomes: eight positive and eight intentional failures**. It uses `cpu14_inherited_width_top` and the two original 98-record wide-straddle programs. These 16 are outside the 2,451 total. Canonical native coverage records 143/144 ordinary bins per profile; the separately preserved width union records 144/144, with zero illegal hits. These are retained metadata observations, not a new coverage reconstruction. [S5] [S15] [S16]

## Tier and delivery-profile inventory

`C` means the actual `cpu14_qualified_core` through `cpu13_core`; `B` means `cpu14_qualified_backend` through `cpu13_backend`; `I` means the manifest classifies an isolated component. The JSON contains exact counts for every named profile, top-source paths, adapters, parameters and original acceptance gates. The per-profile column is canonical positive/failure; for `I`, it is the single isolated run population. [S1] [S3] [S4]

| Tier | Path | Actual declared top | Canonical P/F | P/F per profile or isolated | Extra controls |
| --- | --- | --- | ---: | ---: | ---: |
| `ablation-ftq2-pf0` | C | `cpu13_frontend_ablation_tb` | 32/0 | 8/0 | 0 |
| `ablation-ftq2-pf1` | C | `cpu13_frontend_ablation_tb` | 32/0 | 8/0 | 0 |
| `ablation-ftq8-pf0` | C | `cpu13_frontend_ablation_tb` | 32/0 | 8/0 | 0 |
| `ablation-ftq8-pf1` | C | `cpu13_frontend_ablation_tb` | 32/0 | 8/0 | 0 |
| `backend-matrix` | B | `cpu13_backend_matrix_tb` | 8/0 | 2/0 | 0 |
| `cache` | I | `cpu11_cache_tb` | 2/0 | 2/0 | 0 |
| `capacity` | C | `cpu13_capacity_tb` | 8/0 | 2/0 | 0 |
| `context` | C | `cpu13_context_tb` | 8/4 | 2/1 | 0 |
| `decode-ablation` | C | `cpu13_ablation_tb` | 8/4 | 2/1 | 0 |
| `fast` | C | `cpu13_tb` | 64/0 | 16/0 | 0 |
| `frontend` | I | `cpu13_frontend_tb` | 12/8 | 12/8 | 0 |
| `frontend-matrix` | I | `cpu13_frontend_tb` | 48/16 | 48/16 | 0 |
| `frontend-owner-l1` | I | `cpu13_frontend_owner_matrix_tb` | 8/0 | 8/0 | 0 |
| `frontend-owner-l2` | I | `cpu13_frontend_owner_matrix_tb` | 8/0 | 8/0 | 0 |
| `frontend-owner-l3` | I | `cpu13_frontend_owner_matrix_tb` | 8/0 | 8/0 | 0 |
| `frontend-owner-l4` | I | `cpu13_frontend_owner_matrix_tb` | 16/0 | 16/0 | 0 |
| `frontend-owner-l5` | I | `cpu13_frontend_owner_matrix_tb` | 8/0 | 8/0 | 0 |
| `frontend-owner-l6` | I | `cpu13_frontend_owner_matrix_tb` | 8/0 | 8/0 | 0 |
| `frontend-owner-l7` | I | `cpu13_frontend_owner_matrix_tb` | 8/0 | 8/0 | 0 |
| `frontend-owner-l8` | I | `cpu13_frontend_owner_matrix_tb` | 8/0 | 8/0 | 0 |
| `frontend-reset-matrix` | I | `cpu13_frontend_tb` | 8/4 | 8/4 | 0 |
| `fusion` | I | `cpu13_fusion_tb` | 2/0 | 2/0 | 0 |
| `fusion-backend` | B | `cpu13_fusion_backend_tb` | 8/0 | 2/0 | 0 |
| `inherited` | C | `cpu13_tb` | 64/0 | 16/0 | 0 |
| `lsq` | I | `cpu11_lsq_tb` | 2/2 | 2/2 | 0 |
| `opcache` | I | `cpu13_opcache_tb` | 2/1 | 2/1 | 0 |
| `predictor` | I | `cpu12_predictor_tb` | 1/0 | 1/0 | 0 |
| `predictor-matrix` | I | `cpu12_predictor_matrix_tb` | 2/2 | 2/2 | 0 |
| `service-matrix` | I | `cpu12_service_matrix_tb` | 2/0 | 2/0 | 0 |
| `smp` | C | `cpu13_smp_tb` | 96/0 | 24/0 | 12 |
| `soc` | C | `cpu13_snoop_tb` | 96/0 | 24/0 | 12 |
| `unit` | B | `cpu13_backend_wide_tb` | 8/8 | 2/2 | 0 |
| `unit-small` | I | `cpu13_frontend_tb` | 8/0 | 8/0 | 0 |
| `uvm` | C | `cpu13_uvm_top` | 1632/80 | 408/20 | 8 |
| `wide` | I | `cpu12_aligner_tb` | 1/0 | 1/0 | 0 |

## Adapter and evidence boundaries

The retained module names are compatibility names. `cpu13_core.sv` instantiates `cpu14_qualified_core`, and `cpu13_backend.sv` instantiates `cpu14_qualified_backend`. SMP/SoC campaigns instantiate `cpu13_smp`, whose two `cpu13_core` instances use HART_ID 0 and 1. None of those inherited processor adapters points to the policy core. [S3] [S4] [S17]

Full-core profiles use two durable write ports and predictive operand delivery. The standalone backend compatibility profiles use one durable port and disable predictive early issue to preserve the original fixture contract. Preserve those differences when constructing current adapters. The eight operand controls and 24 SMP/SoC value/owner/early-retirement controls establish distinct passive-checker obligations. [S2]

This review compares every canonical origin contract, checks all 35 top declarations, reconciles the 2,451 recorded result identities, and compares 140 retained canonical/width build-source hashes with the current files. The recorded differences are 0. It does **not** run the legacy archive validators, reconstruct the native databases, or execute any binary. The original committed logs, receipts, compiler records and lossless coverage archives remain the evidence boundary. [S2] [S15]

The 195 isolated outcomes can retain their original component evidence after explicit source and applicability review. Their CPU14 classification does not establish that every tested component is the exact implementation instantiated by CPU15, or that its integration is qualified. The changed **2,224 canonical core/backend outcomes plus 32 adapter controls** need explicit policy-core/backend mappings and current execution evidence. Partial current-policy programs remain separately qualified; this inventory does not assume one-to-one equivalence from similar names. [S1] [S12]

## Highest preserved software and platform workloads

The highest software level in this corpus is **two-hart M/S/U/Sv39 synchronization software**. CPU06 explicitly retains SMP Linux as unclaimed, and CPU13 excludes an OS boot from its finite qualification claim. Linux is not a hidden existing manifest workload or a new prerequisite added by this inventory. [S6] [S14]

| Product | Preserved behavior | Current mapping obligation |
| --- | --- | --- |
| SMP (`smp`) | Emitted M/S/U instructions, real Sv39 mappings, shared AMOADD.D, delegated U ECALLs, one MSIP interrupt, acknowledged remote SFENCE.VMA/FENCE.I after code/PTE changes. | Map both real harts, preserve independent ISA/owner models, all 96 canonical outcomes and 12 durable controls. [S7] [S8] |
| Coherent replay (`soc`) | Two loads and dependent results are invalidated by a real peer store; inclusive replay preserves the older divide and recomputes descendants. Zero traps and interrupts are exact gates. | Preserve two harts, actual coherence and all 96 canonical outcomes plus 12 durable controls. [S9] |
| Translated instruction context (`context`) | Real page tables, PMP, fetched CSR/fence code, remaps/aliases, executable permission changes and instruction-halfword faults; 128 context + 96 fault cells. | Map the core without weakening the original interpreter, exact cell inventory or negative control. [S10] |
| Ordinary full-core/UVM programs | Generated ISA, dependency/recovery, memory speculation, virtual alias and width/straddle/fault instruction programs. | Preserve original selections, feature modes, seeds, checker gates and negative identities in a full explicit map. [S1] [S19] |

Both SMP/SoC campaigns hold DMA request inputs inactive. Their MSIP device use does not establish UART/PLIC qualification. The UVM uncached device address is explicitly byte-backed memory. [S8] [S9] [S19]

CPU15 adds prediction ancestry, software policy controls, checkpoint/restore and retained transport ownership. Its SMP adapter must map those controls and observe the actual accepted/durable request boundaries, rather than copying the old hierarchical aliases unchanged. Runahead is scoped to hart zero, centralized mode, M privilege, bare translation, no MPRV and no PMP configuration; the S/U Sv39 phase cannot be counted as active runahead. [S3] [S8] [S11] [S18]

CPU14-specific backend, memory, reset and formal campaigns outside this inherited corpus remain outside this 35-tier inventory; this report grants them no CPU15 execution credit. [S13]

## Deterministic regeneration and read-only validation

From the repository root:

```sh
python3 cores/cpu15/verification/current/inherited/run.py generate
python3 cores/cpu15/verification/current/inherited/run.py validate
```

`generate` writes only this directory’s `inventory.json` and `README.md`. `validate` recomputes both in memory and checks byte equality; it writes no files and launches no subprocess. The JSON binds every input hash, including this generator, manifests, preserved summary metadata, referenced source files and reviewed documentation. Its success marker means the inventory is reproducible, not that inherited CPU15 qualification is complete.

## Source references

[S1]: ../../../../../cores/cpu14/verification/inherited/sources.json
[S2]: ../../../../../cores/cpu14/verification/inherited/README.md
[S3]: ../../../../../cores/cpu14/verification/inherited/adapters/cpu13_core.sv
[S4]: ../../../../../cores/cpu14/verification/inherited/adapters/cpu13_backend.sv
[S5]: ../../../../../cores/cpu14/verification/inherited/width/README.md
[S6]: ../../../../../cores/cpu06/validation.md
[S7]: ../../../../../cores/cpu06/tb/cpu06_program_pkg.sv
[S8]: ../../../../../cores/cpu14/verification/inherited/adapters/cpu13_smp_campaign.sv
[S9]: ../../../../../cores/cpu14/verification/inherited/adapters/cpu13_snoop_campaign.sv
[S10]: ../../../../../cores/cpu14/verification/inherited/adapters/cpu13_context_tb.sv
[S11]: ../../../../../cores/cpu15/rtl/policy_integrated/cpu15_policy_core.sv
[S12]: ../../../../../cores/cpu15/verification/policy-uvm/README.md
[S13]: ../../../../../cores/cpu14/verification/qualification-contract.md
[S14]: ../../../../../cores/cpu13/verification/contract.md
[S15]: ../../../../../cores/cpu14/verification/inherited/evidence/summary.json
[S16]: ../../../../../cores/cpu14/verification/inherited/evidence/coverage-union.json
[S17]: ../../../../../cores/cpu14/verification/inherited/adapters/cpu13_smp.sv
[S18]: ../../../../../cores/cpu14/verification/inherited/adapters/cpu13_smp_ref_pkg.sv
[S19]: ../../../../../cores/cpu14/verification/inherited/adapters/cpu13_base_uvm_pkg.sv
