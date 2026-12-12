# CPU15 coherent order revocation at width four

This is the exact release-candidate policy core with its existing native
probe and independent ISA/transport oracles. Both seeds exercise ten
cases, including a genuine coherent probe revoking a load whose
predicted and returned values are equal, branch and dependent address
uses, and a real delayed response from a canceled dependent request.
Every ordinary bin is seen and every illegal bin must remain zero.

The separate width-four build changes one actual LSQ verdict so that
replay incorrectly declares the conflicting order legal. Its unchanged
oracle requires the exact order/commit gate fault in case 4, before any
positive completion. Earlier exact CI width-six binaries/logs/coverage
were revalidated from their authenticated artifact without execution.

This is finite evidence for the directed V003 scenarios. It does not
establish every older-store/fence or recovery coincidence.

    bash reproduce.sh /path/to/exact-candidate /path/to/output
    bash reproduce-negative.sh /path/to/exact-candidate /path/to/output
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py /path/to/exact-candidate recorded
    PYTHONDONTWRITEBYTECODE=1 python3 verify-negative.py wrap-order-negative
