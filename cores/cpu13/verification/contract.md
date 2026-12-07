# CPU13 implementation contract

CPU13 extends the completed CPU12 four-wide RV64 core with two separately controlled features. The inherited architectural ISA, service, memory-speculation, coherence and interrupt machinery remains shared. All hardware, behavioral processor/memory references and test stimulus are SystemVerilog. Python drives tools and checks recorded evidence.

## Fusion

The enabled pattern is canonical `LUI rd, upper; ADDI rd, rd, lower`, with a nonzero integer destination. Both instructions must be adjacent accepted dispatch lanes, contiguous original PCs, legal 2-byte or 4-byte encodings, in the same privilege mode, with fallthrough prediction and ordinary nonfaulting integer decode metadata. Canonical compressed forms are eligible only when their original encodings are legal. ADDIW, branches, serializing operations, FP operations, fetch faults and interrupt records are excluded.

Each instruction receives its own ROB lifetime, destination physical register, source version and original instruction metadata. The second source version names the first original instruction. One fused execution handshake computes the sign-extended RV64 LUI result and the result after adding the signed 12-bit immediate. Two independent completion records carry the original tokens and fallthrough PCs. They compete with ordinary execution and memory results on the existing single-result acceptance bus.

Retirement preserves both original instructions and both architectural observations. A fused pair counts as two issued original operations and two architectural instructions, while the fused unit accepts one execution request. A partially accepted dispatch prefix is not retroactively fused. Direct entry to the ADDI starts with its current architectural input and cannot replay the preceding LUI.

Recovery before pair acceptance can dissolve a surviving first member; recovery after acceptance drains killed completions through normal lifetime rejection. Reset clears requests, completion ownership and counters together.

`single_step_i` disables formation of new pairs and limits the retirement prefix to one original instruction per ready edge. This also preserves the first boundary of a pair accepted before the input changed. The caller controls further observation by driving `commit_ready_i`; this interface is not a RISC-V Debug Module or a halt/resume protocol.

## Decoded-operation cache

Default geometry is four sets, two ways and four fixed instruction slots per entry. The set function is `(starting_pc >> 1) % SETS`. Consequently, regularly aligned code can conflict in a subset of sets; the default-capacity experiment reports actual group identities and set occupancy instead of assuming nominal capacity is fully usable.

The cache is downstream of the inherited authorized-byte aligner. It retains instruction fetching, translation, execute permissions and byte alignment. It avoids ordinary decoder activity on hits; it does not claim to bypass instruction memory or page-table work.

Whole-group lookup matches every valid original PC, encoding and length, the exact valid mask, a code epoch, and the decode context. The context contains full SATP, current privilege, floating-point state and every PMP configuration/address entry. A current authorized-byte comparison supplies content identity even though the inherited fetch transport does not expose a physical instruction address. A matching virtual tag alone never grants execution.

Cached payloads are architectural decode templates. They contain no dynamic ROB token, physical register mapping or predictor checkpoint. Current PC, fallthrough, privilege and FRM are restored on use, and the frontend applies its current prediction metadata. Each visit independently selects its accepted prefix and branch termination.

The cache captures a complete authorized group after at least one slot is actually enqueued. A fill is a separate pending owner and installs on a later edge only if enable, code/context identity, frontend epoch and recovery state still permit it. Context changes and FENCE.I-related invalidation clear resident representations and reject obsolete pending fills. Branch recovery cancels pending work while content-qualified resident entries may remain. Reset cancels every owner.

Partial-hit merging and payload compaction are disabled. CPU13-V008 is the original conditional requirement for those extensions. Partial consumption, original slot identity, conflict replacement and source handoff remain mandatory under V006, V007 and V012.

## Measurement definitions

- Architectural instructions are the independent interpreter's `minstret` count. Terminal trap records are reported separately in the retirement-record total.
- Allocated/issued original operations count original dynamic instructions, including speculative work where applicable.
- Execution requests count accepted ordinary execution requests, LSQ execution events and fused execution requests. A fused request accounts for two issued originals.
- Decoded operations count accepted original slots at the actual frontend enqueue boundary. Fresh and cache-hit operations partition that count; wrong-path work can therefore exceed retired instructions.
- Decoder-active cycles/lanes count the gated ordinary decoders. These are activity measurements, not physical energy estimates.
- Occupancy, valid slots and fragmented slots describe stored whole-group payloads. A captured group may contain slots beyond the accepted dynamic prefix; useful work is measured by accepted hit operations separately.
- Source transitions occur at accepted enqueue handoffs. The combinational selector adds no dedicated handoff bubble; downstream stalls are not relabeled as source-switch overhead.

The architectural ablation deliberately uses 16 sets by four ways to make warmed alternate-entry behavior reachable. The separate 4-by-2 default-capacity sweep measures 16/32/48 original loop-body instructions and four halfword offsets, with the same independent architectural checks. Every inherited integration campaign also retains default geometry.

## Verification limits

The requirement ledger and source-bound certificates state finite obligations. Reduced actual-RTL formal cases establish their specified bounds and geometries, with every required reachability cover; they do not establish an unbounded whole-core theorem. ISA certification, operating-system boot, physical timing/area/power sign-off and absence of timing channels are not claimed by this stage.
