# CPU8 full decoded-FIFO recovery

This executed supplement addresses the frontend part of CPU08-G007's original
queue-full/redirect obligation. The unchanged production `cpu08_frontend` fills
its four-entry decoded FIFO naturally while dispatch is blocked. A public
redirect occurs on an explicitly observed full edge; no internal state is forced.
The test checks FIFO clearing, epoch advance and target selection.

The 18 cells cross additional full holds of 0/1/8 cycles, memory-response delays
of 0/1/7 cycles, and post-recovery dispatch widths of one/two. Dispatch remains
blocked on the redirect edge, as required by the integrated backend's recovery
interface. Every cell subsequently holds a genuinely accepted target-A fetch,
redirects again to target B, and returns the old response. The old transaction
must drain exactly once without installing a fetch word. Four newly accepted
instructions must have the exact target-B PCs and literal instruction bits.
The old stream, target A and target B contain different ADDI immediates.

The memory responder is an independent read-only SystemVerilog platform model.
The actual frontend's decoder, translation interface and execution modules are
compiled from the stage source manifest. The test does not execute a replacement
CPU, inject private state, or claim a full FIFO can coexist with an otherwise
unreachable speculative fetch. Full-FIFO recovery and the later in-flight fetch
recovery are separately observed within each cell.

Two isolated observation controls must stop at their specific checker before
any completed cell: `CPU08_FRONTEND_FIFO_CLEAR` for a corrupt observed FIFO count,
and `CPU08_FRONTEND_STALE_RESPONSE` for a corrupt observed retained-word bit.
These validate the checker; they are not production RTL defect claims.

Build and run receipts retain source and compiler identities, exact commands,
binary and log hashes, positive observations, and the named negative outcomes.
Portable review requires Python and committed files only:

```sh
python3 tools/cpu08-backlog7-frontend.py check
python3 tools/cpu08-backlog7-frontend.py self-test
```

Replay uses `run --verilator /path/to/verilator --jobs 1`. This finite supplement
complements the independent backend queue-full/branch product and the other
mandatory CPU8 suites; it does not close G007 by itself.
