# CPU15 full-core ordinary refill wins over a same-bank speculative fill

The actual CPU15 policy core runs the same program with all four combinations
of value prediction and runahead. The bounded provider holds two real coherent
responses, one from the original architectural root and one from a runahead
read mapping to the same bank. It releases them in accepted order. The
speculative response arrives one cycle after the ordinary physical return,
exactly when the ordinary response reaches the data cache.

The monitor requires a genuine normal lower response transfer and bank write,
a matching-version non-canceled exploratory fill to that bank at the same
cache boundary, no coincident write request, and rejection of only the
exploratory fill. The independent ISA checker and archived trace verify that
retirement agrees under all four configurations and that there is no ordinary
read of the wrong-path speculative address. Production RTL and the shared
coherent provider are unmodified; finite stimulus controls its existing holds.

This is one same-bank schedule, not all normal/experimental traffic combinations
and not full CPU15 sign-off. Reproduce with exact candidate
6468285166334f80b05d4eead917baf05ac46f52, Verilator 5.054 and GCC 14.2:

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    python3 verify.py .
