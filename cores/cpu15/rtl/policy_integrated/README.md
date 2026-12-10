# CPU15 privileged speculation policy

`cpu15_policy_core` is the CPU15-local extension of the architectural-runahead core with retired software controls and an explicit predictor/runahead domain identity. The older `cpu15_runahead_core` and its source-bound evidence are preserved unchanged. Evidence for that older top does not automatically qualify this derivative.

## Architectural interface

These two addresses are implementation-private machine-mode CSRs. They are part of this curriculum core's contract, not a claim that the RISC-V ISA standard assigns these functions to them.

| CSR | Name in this implementation | Reset value | Implemented state |
|---|---|---|---|
| `0x7c0` | `CSR_POLICY_CONTROL` | `3` | Bit 0 permits value prediction; bit 1 permits runahead. Reserved bits read zero and writes retain only bits 1:0. |
| `0x7c1` | `CSR_POLICY_DOMAIN` | `0` | Twelve-bit software label. Reserved bits read zero and writes retain only bits 11:0. |

The ordinary CSR instruction path implements CSRRW/CSRRS/CSRRC and their immediate forms. Reading and writing retain the instruction's normal suppression semantics: for example, CSRRS with source register x0 reads without writing, while a nonzero source register containing zero still requests a write. Custom CSR accesses in U or S mode take an illegal-instruction exception and do not change policy state. Suppressed custom accesses are not forwarded into the inherited CSR bank.

A legal write changes state only when its instruction retires. The inherited serialized service issues policy instructions at an architectural boundary; policy writes retire alone and cannot overlap committed load training or a live runahead/prediction cohort. The predictor is flushed at that boundary. The current inherited service also flushes for read-only CSR operations; a read therefore cannot be assumed to preserve predictor history. A plain FENCE retains history, while the existing trap, privilege, translation and instruction-context invalidations remain in force.

The external `value_prediction_enable_i` and `runahead_enable_i` pins are additional caps:

```text
value prediction enabled = external value-prediction cap AND control[0]
runahead enabled         = external runahead cap AND control[1]
```

Software cannot override a deasserted external cap. The native qualification holds those external configuration pins stable per execution and changes software policy through real fetched CSR instructions. Cold and warm core reset restore the CSR reset values; labels and enables are not persistent state across reset.

## Domain identity and ownership

The 16-bit internal domain is:

```text
{ 2'b00, effective_data_privilege[1:0], software_label[11:0] }
```

Effective data privilege is the current privilege, except that machine mode with MPRV set uses MPP. With label zero, bare machine mode therefore uses domain `0x3000`. The maximum representable domain is `0x3fff`, leaving the ordinary transport sentinel `0xffff` distinct.

The full domain is used in predictor lookup, predicted-value ownership, validation tracking and committed training. Runahead captures it in the trigger/checkpoint owner and preserves that owner through instruction fetch and prefetch transport. The policy-local adapter verifies an admitted explorer context against the current policy domain and preserves the existing full-owner and request-lifetime checks. It does not truncate the domain or replace it with a fixed zero.

Software is responsible for assigning the label at its intended context boundary. Changing a label currently flushes predictor history; this implementation does not promise simultaneous retention of multiple software domains. The label is not an ASID, a translation mechanism, a cache partition or a general isolation proof.

## Source organization

| File | Role |
|---|---|
| `cpu15_policy_pkg.sv` | Private CSR addresses and public policy observation structure. |
| `cpu15_policy_csr.sv` | Retirement-gated custom state around the preserved `cpu11_csr`. |
| `cpu15_policy_service.sv` | Serialized architectural service using the policy CSR bank. |
| `cpu15_policy_prediction_control.sv` | Domain-aware lookup, ownership and committed training. |
| `cpu15_policy_backend.sv` | Passes actual domain identity into prediction admission and control. |
| `cpu15_policy_adapter.sv` | Domain-aware exploration ownership with the existing physical request rules. |
| `cpu15_policy_core.sv` | Connects effective privilege, software label, external caps and all components. |

The source list in the [policy campaign](../../verification/policy-completion/) is the authoritative compilation order. Shared earlier modules remain imported from their certified locations; these seven derivatives add the policy behavior without editing those historical source cohorts.

## Qualification boundary

The policy core exposes `VALUE_PREDICTOR_ENTRIES` (default 16) and
`VALUE_PREDICTOR_THRESHOLD` (default 2) as elaboration parameters. They propagate
through the real backend and prediction controller to the last-value table.
Confidence remains two bits. The predictor's existing parameter checks require
a positive power-of-two table and a threshold from 1 through 3. The
[confidence campaign](../../verification/confidence/) qualifies the finite
capacity 1/4/16 by threshold 1/2/3 product on the six-wide core; these results do
not imply that every legal table size has been qualified.

The [current status](../../../../CPU15_STATUS.md) and the policy campaign's accepted certificate state which native executions have actually passed. The intended finite product covers real CSR forms and access suppression, reserved-bit behavior, delayed retirement, U/S denial, software domain transitions, effective privilege, disable/reenable training and software-controlled runahead with a nonzero owner domain. Mutation controls must independently detect premature state changes and domain/flush errors.

Runahead retains its original admission envelope: a suitable unresolved ROB-head load, machine mode with bare translation, no active PMP configuration, MPRV clear, no live value-prediction cohort, hart zero and centralized operands. Adding policy controls does not broaden that architectural envelope. Complete CPU15 UVM, cumulative software, recovery-product, identity-lifetime and performance obligations remain governed by the original requirement register.
