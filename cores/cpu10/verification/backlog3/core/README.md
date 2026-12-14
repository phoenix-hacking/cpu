# CPU10 production-core recovery and cold-reset witnesses

Actual CPU10 core, frontend, execution units, CSR unit and L2 execute instruction bytes against the independent SystemVerilog RV64 interpreter and byte memory. The core has eight backend entries; CPU10 retains its actual 48/48 default PRFs here.

The 12 precision cells cross misaligned-load fault / taken-branch recovery, U/S/M origin entered through actual PMP configuration and MRET, and memory-delay schedules 0/7. Each program commits a real FP divide-by-zero flag, holds older integer divides, executes a younger invalid FP operation, and queues a younger store. Its invalid result and pending store are observed. Full retirement, CSR, and bus checks establish that only the old FP flag remains and no younger GPR/FP/memory effect escapes. The FP special-value oracles are fixed independent IEEE values; no DUT arithmetic helper supplies the answer.

The 12 reset cells cross an active MDU / completed younger FP output / accepted memory job with two reset durations and two memory schedules. Every reset cut observes an actual dirty L2 line and occupied backend. Joint reset cancels core, FU, cache and external memory ownership. The subsequent fresh program loads distinguishable new memory and checks reset FP/architectural state. This tests the declared cold reset; no warm persistence is claimed.

Run `python3 tools/cpu08-10-backlog3-core.py run --cpu 10 --verilator /path/to/verilator`; check archived raw logs and bound inputs with `python3 tools/cpu08-10-backlog3-core.py check --cpu 10`. The corrupted committed-flag observer must fail with exactly `B3_CORE_PRECISE_FLAGS` before a counted cell. This supplement strengthens the backend products, not whole-stage graduation or exhaustive ISA certification.
