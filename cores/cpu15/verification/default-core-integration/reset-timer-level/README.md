# CPU15 pending timer across warm reset and software rearm

This adds a distinct DRAIN case to the warm reset and real trigger return
witness. All original recovery/ownership checks are retained. Rather than
remove the external machine timer level at reset acknowledgement, the
provider keeps it asserted through architectural restart and explicit
software rearm. The independent instruction model checks all retirement.
The test requires exactly one correctly reported machine timer interrupt
at the instruction immediately following the enabling CSR, and a checked
MRET to that same PC. The provider drops the interrupt only in response
to the observed architectural interrupt. Machine state must still clear
at reset and no old owner may circulate; the same genuine stale-response
challenge is independently checked.

This is an actual core-input timer level, not a timer-device test. The
single DRAIN workflow does not qualify remaining controller, trap,
transport or board states, nor full stage sign-off.

Run the sibling trigger setup and level variant on exact release candidate
6468285166334f80b05d4eead917baf05ac46f52, with pinned Verilator 5.054 and
GCC 14.2. Use a fresh output directory. This does not rerun the sibling
campaign; the sibling setup generator only supplies source text.

    bash reproduce.sh /path/to/exact-candidate /path/to/output
