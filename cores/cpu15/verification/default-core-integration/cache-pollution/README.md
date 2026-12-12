# CPU15 integrated runahead cache eviction

Four mechanism configurations execute exactly the same program on the actual
policy core: both off, value prediction only, runahead only, both on. The
program primes demand word A and then stalls the dependent root read. The
true branch skips word B. Exploration suppresses that branch because its
input is poisoned; it prefetches B, which conflicts with A in the data cache.
The next architectural load re-reads A. B never issues as an ordinary
architectural data read. There is no mutation of production RTL.

Without runahead, the architectural A re-read hits. With runahead, B
replaces A and causes one extra physical A read. The complete independent
ISA traces match, including the result and final coherent store. The
architecture stays correct; the performance event is an extra miss.
This is one explicit replacement workload, not aggregate speed, an
integrated late-fill case, or full stage sign-off.

Use exact candidate 6468285166334f80b05d4eead917baf05ac46f52, with
Verilator 5.054 and GCC 14.2, and a fresh output directory:

    bash reproduce.sh /path/to/exact-candidate /path/to/output

To check source-bound archived traces and observations without rebuilding:

    python3 verify.py .
