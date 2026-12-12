# Full-core CPU15 tag exhaustion during actual active exploration

The unchanged release CPU15 uses its supported 64-tag test parameter.
A bounded coherent provider retires every old physical owner before
certifying reuse and holds that acknowledgement. The independent
transport checker tracks complete core owners, exact physical request
and response bytes, and every numeric tag in each provider epoch.

Each width and seed runs four ablations of a common RV64 program. Both
runahead-enabled cases exhaust the physical namespace during actual
EXPLORE with accepted physical work remaining, restore architectural
state, then reuse tags only after provider certification. Value
prediction still admits and safely replays the real wrong-value case
when enabled. The ISA and store oracles compare all retirements with
the disabled baseline.

This extends the separate full-width guard test into real CPU15
integration under a smaller namespace. It does not assert warm reset
or model a provider that violates its old-response certificate.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py .
