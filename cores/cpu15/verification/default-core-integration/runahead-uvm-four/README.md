# Four-wide architectural UVM runahead and warm reset

The pinned production-named CPU15 candidate passes the same six placements over two seeds at four-wide issue. The only fixture-source change from the separately archived [six-wide run](../runahead-uvm/README.md) is `WIDTH=4`. All twelve cases have independent retirement, store and ownership checks plus the passive architectural UVM monitor.

No accepted six-wide case was rerun. The two-width finite test does not generalize to every provider, recovery coincidence or temporary-store byte history, and is not full-stage sign-off. Archived logs redact build paths and strip trailing whitespace.
