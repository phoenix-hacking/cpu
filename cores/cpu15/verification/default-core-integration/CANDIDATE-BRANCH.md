# CPU15 default integration branch

This branch promotes the three exact previously qualified policy RTL files
for broader regression. Main remains unchanged until these broader tests
and the release review are complete. The older common guard and separately
qualified closure-policy core are not changed.

Use the [historical evidence reproducer](replay-pinned-evidence.sh) for the
archived release-candidate receipts. It keeps the original baseline sources
and these tested candidate bytes distinct. The two-hart OpenSBI receipt proves
firmware flow with the candidate, not Linux userspace. Any new Linux program
must run under its own binary/checkpoint identity and record its own verdict.

The overall CPU15 sign-off ledger remains open.
