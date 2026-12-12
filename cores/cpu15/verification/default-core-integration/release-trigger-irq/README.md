# Exact-candidate CPU15 timer coincident with the physical trigger return

The prior independent trap, checkpoint and ISA oracles are preserved.
The release-candidate RTL differs from that earlier policy-core run.
This suite checks both widths and both seeds when a genuine owned
coherent return meets a machine timer input in ENTRY, EXPLORE, DRAIN or
RESTORE, with short and delayed finite provider holds.

The actual interrupt must occur at the restored trigger PC, once, with
the declared cause and handler, and the handler's MRET must continue the
checked program. EXPLORE's notification moves to DRAIN when a timer
cancels exploration, while a RESTORE response suppresses notification.

This does not check the platform interrupt wiring, warm reset,
unbounded provider delays or full architecture graduation.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py recorded
