# Exact arithmetic and completed CPU8 proof campaign

The original ../formal compiler driver, scripts, model receipts and production
source snapshot remain immutable inputs. Its combined cover attempt reached
twelve goals before the solver exited unexpectedly. It is an incomplete attempt,
not qualification. The qualified campaign is tools/cpu08-backlog7-proof.py.

First, an all-input four-bit theorem proves equality of zero-extended signed
32-bit remainder by five and zero-extended unsigned four-bit remainder by five.
The first five original operands are syntactic zero extensions of three/four-bit
values, so this theorem applies without assumptions. A dependency cone copied
from each actual compiled model then proves all six operands have zero upper
28 bits after those first five exact substitutions. The sixth operand depends
only on earlier expressions, making the argument noncircular. These cone
proofs impose no input, state or service assumption. Only six remainder
expressions change; all state transitions, input widths, 64-bit values and
identities, assertions and assumptions are otherwise byte-identical.

Individual cover queries read the named, latched source witness vector with the
initialized reset monitor high. They add one cover function for one chosen bit
and remove the old cover-discovery comments. All old functions and transitions
remain. A VCD must contain each requested bit, and all thirteen are required.
This avoids reliance on frontend cover-cell numbering. Only the six-owner drain
cover uses immediate fair service; other covers retain symbolic timing. Cover
stimuli never constrain the safety or rank implications. Cover/negative environments
also require an unaccepted completion to remain presented until acceptance; every
VCD is independently checked for that retention condition. Yices or Z3 may execute a recorded query; its exact solver command and completion
banner are checked. Arithmetic theorems use Yices.

The step and repair initial-state predicates must be literally true, so all
one-step implications start from arbitrary current state, not a reset-limited
state. Shared preparation is followed by disjoint queries and final assembly.

The original 22 invariant conjuncts and 12 consequences retain their complete
symbolic domains and exact selectors. The natural-number and response-arbiter
rank lemmas support the parent README's explicit eventual-service proof. Three
actual RTL counterexamples and three unchanged-source repaired implications are
mandatory. Unknown, EOF, timeout, missing traces, wrong commands or changed
source/model artifacts cannot pass.

Portable review commands require ordinary Python only:

    python3 tools/cpu08-backlog7-proof.py check
    python3 tools/cpu08-backlog7-proof.py self-test

Replay uses run --yosys-pythonpath PATH --smtbmc PATH --yices PATH --z3 PATH; --rebuild
re-executes original frontend commands before the qualified proof campaign.
