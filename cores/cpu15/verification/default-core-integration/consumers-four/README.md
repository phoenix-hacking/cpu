# CPU15 predicted dependence on the exact four-wide release candidate

The existing independent oracle checks dependent ALU, branch,
address and store consumers across correct/wrong prediction and
validation timing, with matching disabled controls. It checks true
ISA retirement and independently authorizes writes at the coherent
memory boundary, not merely a queue offer.

Both seeds are elaborated and executed on the exact candidate at
width four. Prior width-six raw results/native coverpoints are
revalidated from the authenticated artifact, never rerun. This is
the finite consumer timing product, not every recovery or ownership
composition and not architecture sign-off.

    bash reproduce.sh /path/to/exact-candidate /path/to/output
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py /path/to/exact-candidate recorded
