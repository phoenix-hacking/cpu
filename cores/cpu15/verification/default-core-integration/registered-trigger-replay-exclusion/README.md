# Registered runahead trigger versus active value replay

The verified active-cohort exclusion is reused at the exact source
hashes. The actual controller registers a matching physical return,
but its trigger notification still requires active runahead. The
ordinary prediction controller only requests or acknowledges replay
while its separate value cohort is active.

Those two specific control events cannot occur together. This rules
out the registered-trigger version of the all-events coincidence even
if branch, trap and interrupt requests are left unconstrained. The
removed-exclusion control permits the coincidence.

The physical transport return is not the registered controller event.
The proof intentionally does not claim to exclude retained physical
responses after restore, nor does a satisfiable projection establish
their reachability. Keep those cases separate from the infeasible
registered-trigger product.

    python3 check.py /path/to/exact-candidate /path/to/z3 /path/to/output
