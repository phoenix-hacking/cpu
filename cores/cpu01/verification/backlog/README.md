# CPU1 zero-register, illegal-encoding and fence closure

This finite campaign closes CPU01-V007, CPU01-V008 and CPU01-V011 against the
current standalone RTL. It does not close the ALU/control formal requirements,
remaining fault/timing crosses, full ISA certification or stage graduation.

The bench drives only public instructions and memory handshakes. A separately
calculated full retirement record is compared after every instruction. The
whole GPR bank is then read, never forced, to check older state and x0. Failed
accesses retain their exact PC/cause/value and cannot produce a store or a
register update. Terminal traps are observed for two more clocks to reject a
duplicate retirement. The responder's success/error decision is part of the
CPU1 EEI: failed transactions have no external write side effect.

## Products

* **V007:** all 37 nonterminal RV32I opcode classes, crossed with every meaningful
  nonempty combination of x0 source/destination roles. Loads and stores run
  both successful and error responses; nonmemory classes have no data response
  to fail. Immediate instructions have no register rs2. Upper-immediate and JAL
  have only a destination. Stores/branches have no destination. Source names
  hidden in immediate fields are therefore not counted as register roles.
  Every load into x0 still produces a real request and takes an injected fault.
* **V008:** nine independently executed predecessor classes (register/immediate
  arithmetic, LUI, AUIPC, load, store, branch, jump and fence) precede each
  reserved/unsupported-field case. The opcode partition enumerates all 117
  unsupported opcodes. All reserved OP funct7/funct3 pairs and shift-immediate
  funct7 combinations are enumerated, along with every reserved funct3 in
  branch/load/store/JALR/FENCE. SYSTEM enumerates all 4,094 reserved immediate
  values with zero register fields, six forbidden register-field forms of
  ECALL/EBREAK, and all seven unsupported CSR funct3 values at CSR 0x300.
  ECALL and EBREAK each have a separate precise-trap case.
* **V011:** all 16 predecessor masks × 16 successor masks × actual load/store
  predecessor × actual load/store successor × zero/nonzero reserved register
  fields. The additional 15 nonzero fm values check conservative base-FENCE
  handling, including FENCE.TSO. An outstanding older memory transaction at
  fence execution is unreachable in this one-in-flight core: the public
  driver explicitly requires its successful response and retirement before
  the fence's fetch can be accepted. The fence's own fetch is also drained
  before its retirement. There is no separate I/O queue in this EEI; the I/O
  mask bits are nevertheless enumerated.

Every cell runs under both zero and three-cycle request/response delays.
Three deliberate retirement-observation corruptions must fail at the exact
`CONTRACT_RETIRE` checker, separately for x0 loads, illegal instructions and
fences. These controls validate the checker and do not contribute coverage.
The external memory contract and allowed architectural behavior are unchanged.

## Reproduction

```sh
python3 cores/cpu01/verification/backlog/run.py run --verilator /path/to/verilator --jobs 2
python3 cores/cpu01/verification/backlog/run.py check
```

`check` re-parses the committed raw logs, rejects duplicate/missing/extra cells,
verifies counts and exact negative diagnostics, and checks all source/log
SHA-256 identities. It needs no simulator or ignored build directory. `run`
regenerates evidence, then updates only the three named requirement rows after
all measurements and checks pass. Tool/compiler versions and invocations are
recorded in `results.json`.
