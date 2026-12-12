# Four-wide replayed-store validation

The four-wide release candidate uses the same source and verification-only fault as the [six-wide store run](../store-visibility/README.md), with only the elaboration parameter changed. Both healthy seeds retire the corrected load and place 12 on the real accepted dependent store (272 independently checked retirements). The faulty build places 10 on that same accepted transaction and fails the intended independent architectural store checker, not the transport-byte checker.

This extends the concrete V012 store-boundary witness to four-wide. It is not a release promotion or full-stage sign-off. The archived logs redact build paths. The parent receipt records the identical source inventory; reproduction uses the prior generator with the four-wide elaboration option.
