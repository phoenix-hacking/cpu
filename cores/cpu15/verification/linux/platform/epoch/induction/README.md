# Exhaustive CPU15 board epoch-barrier check

The checker reads the exact published barrier's continuous assignments and
two non-reset register updates. It interprets only a restricted, checked
SystemVerilog expression grammar, with fixed bit widths, and rejects
different source identities, unrecognized syntax or changed inventories.
It starts from the reset ledger with no outstanding work.

Across all 65,536 Boolean input and abstract ledger combinations, 16,056
satisfy the enumerated interface preconditions. The check proves that:

- Certification is solicited, gates new admission to both harts, and cannot
  occur with an owned transaction or an offered board or fabric response.
- The ledgers remain clear after every admissible certification edge.
- A serialized provider maintains single hart ownership, and a live board
  transaction cannot disappear without a response handshake.

The check covers 192 certification vectors, 64 with both harts requesting
certification together. It deliberately checks protection against offered
responses at the boundary even when an offered response does not fire.
An in-memory hardware-expression mutation that ignores the offered board
response, and one that removes request gating, each produce the expected
distinct counterexample.

Run from repository root:

    python3 cores/cpu15/verification/linux/platform/epoch/induction/check-epoch.py cores/cpu15/verification/linux/platform/epoch/cpu15_boot_epoch_barrier.sv

This is a local, exhaustive transition proof under the published serialized
provider contract. It does not prove provider liveness, DMA service,
arbitrary duplicates after acknowledgment, or arbitrary CPU speculation.
It is complementary to the separately observed board, kernel, and
warm-reset executions, not a CPU15 graduation result.
