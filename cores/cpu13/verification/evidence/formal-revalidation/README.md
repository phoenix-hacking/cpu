# CPU13 original formal proof: environment revalidation audit

This bundle records successful revalidation of a genuine completed GitHub formal
campaign. The original proof certificate, proof metadata, assertions, bounds,
models, logs and witnesses were not rewritten. Revalidation did not execute a
new hardware proof.

## Original proof and accepted scope

- Repository: [phoenix-hacking/cpu](https://github.com/phoenix-hacking/cpu).
- Original workflow: [run 47898076010](https://github.com/phoenix-hacking/cpu/actions/runs/47898076010).
- Original formal job: [146905937922](https://github.com/phoenix-hacking/cpu/actions/runs/47898076010/job/146905937922).
- Original commit: `dc5e12b21c01aa01a37cae22d5a92645c276796c`.
- Original artifact ID: `16098971733`, name
  `cpu13-formal-dc5e12b21c01aa01a37cae22d5a92645c276796c`.
- Original artifact ZIP SHA256:
  `20e97e3466acf24963107bd805312a81b4abe3255452564c53d414e7e2ba4813`.
- Exact original certificate SHA256:
  `84cb6f1e6e21445a0608435816ae61e21e015c55031536bd757f27bbed485e61`.

The unchanged `cores/cpu13/verification/formal/run.py --validate` accepted all
14 safety cases, 84 cover obligations and 98 certificate cells. All three backend
models retain 275 assertions, six covers and bound 18. The four fused-execution
cases use bound 14; the seven operation-cache cases use bound 18. The existing
17 acceptance/solver tests passed. The current non-UVM canonical record
`fast-seed-1-f1c1` also passed unchanged validation, checking compatibility with
81 simulation source files.

These are finite actual-RTL checks of the documented parameter configurations
and ownership scenarios. They are not an unbounded or monolithic whole-core
theorem. The original certificate retains its full limitations.

## Genuine matching environment

The official Python release archive was downloaded and checked against its
published SHA256 before extraction. Its actual interpreter reports:

```text
3.12.16 (main, Oct 26 2026, 02:50:49) [GCC 13.3.0]
```

The interpreter runs at its recorded
`/opt/hostedtoolcache/Python/3.12.16/x64/bin/python3` path inside a private mount
namespace. The current checkout is exposed at the original
`/home/runner/work/cpu/cpu` path. The unchanged pinned bootstrap generated matching
entrypoints naturally using a privately installed, hash-verified official pip
26.2.2 wheel. All 29 recorded tool-file SHA256 values match. The original complete
proof archive is exposed read-only; current source and tool inputs remain
read-only. The host OS was not replaced, and the host checkout's tool installation
was not modified.

`python-release-provenance.json` preserves the official release metadata.
`revalidation.json` preserves the exact separate revalidation record, including
Python binary/library hashes, pip wheel provenance, source hashes, actual command
vectors, original proof origin, successful exit statuses and output hashes.
Its original absolute paths remain unchanged; `manifest.json` maps those paths
to the exact copies retained in this bundle.

## Audit contents and historical launcher

`original-formal-evidence.json` is byte-identical to both the GitHub artifact's
certificate and the certificate restored to the checkout. `logs/` contains the
accepted formal, test and canonical output logs with their original action
receipts, plus the bootstrap output. `original-case-inventory.json` records the
emitted-model assertion and cover counts.

`namespace.py` is the reviewed current launcher. `namespace-initial.py` preserves
the earlier launcher used for the test and canonical checks. Its bytes were
reconstructed by reversing the documented scratch-only changes, then verified
against the SHA256 captured in both original action receipts:
`13c21d30064e11370e0d931249127c8ed29da6d1b4fc3a08b7c3abb962d73b1f`.
The initial launcher shortened log names through `Path.with_suffix`; the two
actual actions occurred in distinct seconds and their logs and hashes remain
intact. The current launcher preserves the full timestamp and action in each
filename and explicitly clears inherited `PYTHONPATH`. No proof source or
validator changed. The historical launcher is retained for audit only.

Every referenced action JSON and log hash was checked; each embedded action
record matches its separately retained receipt exactly. Both historical launcher
hashes, the original archive/certificate relationship, the recorded runtime-file
hashes and all 19 current formal source hashes were also checked. No audit
inconsistency was found. To verify the packaged files:

```bash
sha256sum -c SHA256SUMS
```

The checksum list covers every other file in this bundle, including the manifest.
Large Python/tool installations, the proof ZIP/models and simulation products are
not duplicated here. This bundle is an audit record, not a self-contained
reconstruction installer. It contains no signed download URLs or credentials.

## Remaining aggregate qualification

At the time of this audit, the current UVM campaign and aggregate graduation gate
were owned separately and were not rerun for packaging. This bundle does not
claim that CPU13 has graduated. Once the current UVM outcomes, report and guard
certificate are complete, the existing reconstructed environment can run:

```bash
python3 /workspace/scratch/bcbacc1a0112/cpu13-original-env/namespace.py write-finish
python3 /workspace/scratch/bcbacc1a0112/cpu13-original-env/namespace.py graduation
```

`write-finish` executes the original `tools/finish-cpu13.py --write --bind`. Only
`cores/cpu13/verification/evidence/` and `requirements.json` are writable through
that launcher. `graduation` executes the original `make graduation CPU=13` with
repository files read-only. Private temporary files and separate launcher logs
remain writable. The exact namespace command can be inspected without execution
by adding `--describe` to either action. Final integration and publication belong
to the parent completion task.

Proposed publication directory:
`cores/cpu13/verification/evidence/formal-revalidation/`.
