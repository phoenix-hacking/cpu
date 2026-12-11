# Inherited UVM pilot on CPU15

The unchanged CPU14/CPU13 UVM fixtures now instantiate the actual six-wide
CPU15 policy core through the published compatibility adapter. CPU15
speculation is disabled in this mapping. The native Verilator host build
uses the inherited hot-O1/slow-O0 recipe and pinned Accellera UVM and Z3.
Architectural checks, stimuli, seeds and required fatal IDs are unchanged.

The [accepted pilot](pilot-evidence.zip) contains four smoke executions (one
per delivery profile) and eight exact checker-negative executions (one
external value fault and one internal fusion ownership fault per profile).
Every positive result preserves its full, lossless native Verilator coverage
database; the archive validator reconstructs the exact bytes and checks that
no positive database hits an illegal functional bin. These are 12 explicitly
selected outcomes from the 1,720-outcome UVM inventory, not closure of that
inventory or qualification of the final selective-replay core.

```sh
python3 tools/cpu15-inherited-uvm.py inventory
python3 tools/cpu15-inherited-uvm-pilot-evidence.py validate
```

## Centralized profile

The [source-bound result ledger](profile-0-ledger.json) records the complete
centralized profile: 408 positive and 22 exact checker-negative outcomes.
The independently reconstructed native coverage hits 142 of 144 ordinary bins
and zero illegal bins. The two unhit bins are compressed instructions allocated in
lanes 4 and 5; they remain open. The other delivery profiles are separate.

The ledger pins every raw log and coverage database and the SHA-256 of the
13 MiB lossless profile archive. Archive validation is reproducible with:

```sh
python3 tools/cpu15-inherited-uvm-profile-evidence.py validate 0 --archive profile-0-evidence.zip
```

## Banked profile

The [banked ledger](profile-1-ledger.json) records 408 positive and 22
exact checker-negative outcomes. Native coverage reaches 142 of
144 ordinary bins and hits zero illegal bins. The archive is
validated independently using
`python3 tools/cpu15-inherited-uvm-profile-evidence.py validate 1 --archive profile-1-evidence.zip`.

## Clustered profile

The [clustered ledger](profile-2-ledger.json) records 408 positive and 22
exact checker-negative outcomes. Native coverage reaches 143 of
144 ordinary bins with zero illegal hits. Validate the raw archive
with `python3 tools/cpu15-inherited-uvm-profile-evidence.py validate 2 --archive profile-2-evidence.zip`.

## Steered profile and aggregate

The [steered ledger](profile-3-ledger.json) records 408 positive and 22 exact
checker-negative outcomes. Native coverage hits 143/144 ordinary bins
with zero illegal hits. Combined with the separate width supplement,
[the aggregate ledger](aggregate-ledger.json) accepts all 1,720 canonical
outcomes and 16 width outcomes and reaches 144/144 ordinary bins in all
four delivery profiles. This is inherited UVM compatibility on the policy
core with CPU15 speculation disabled; CPU15 stage graduation is open.

```sh
python3 tools/cpu15-inherited-uvm-aggregate.py validate
```
