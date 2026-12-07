# CPU13 observation ownership

Fusion request acceptance owns two live original instruction tokens. Each result is accepted separately through the existing shared result bus. The independent UVM and coherent-system ledgers derive the internal producer relationship from original instruction bytes; they do not relax the ordinary source-ready check or treat an internal fused input as an already completed physical register. Retirement and side-effect authorization still use the original in-order architectural stream.

Decoded-cache event ports are compacted in causal order and every consumer filters `valid` entries. Within one edge, invalidation precedes an older pending install/reject, then lookup, accepted consume and new capture. An event carries its identity, frontend owner/epoch, code epoch, full context, original slot masks/PCs/bytes/lengths and relevant way. Consumers must not infer acceptance from a lookup or from a held hit.

Only the real frontend FIFO enqueue mask drives `OC_CONSUME`. The core fixtures preserve that source attribution through FIFO ordering, FTQ dispatch ownership, dynamic backend token and original retirement. That chain makes a claimed alternate-entry or warmed-target cache hit belong to the actual retiring instruction.

The cache equivalence unit independently reconstructs the same public protocol from its inputs, compares every valid event and every debug counter, and separately compares selected decode templates with a fresh decoder. The real-context fixture then establishes that the integrated service actually performed translation and permission checks; supplied unit fault flags alone do not establish that system property.

The original inherited frontend/FTQ and memory events remain unchanged. Their precise transport and owner meanings are documented in the CPU11 and CPU12 folders and retained in CPU13's inherited independent monitors.
