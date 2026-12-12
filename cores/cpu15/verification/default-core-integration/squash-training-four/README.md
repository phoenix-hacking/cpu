# CPU15 four-wide training after a wrong-value replay

This uses the exact release candidate with an additional native
observer at the real retirement edge. The discarded prediction owner
never trains. The distinct corrected producer retires a fresh load
with value nine and trains on that exact edge, under both seeds.
A separate build makes the real predictor train prematurely on the
killed owner; the unchanged checker observes and rejects that event.

The older six-wide verification is retained. This directed four-wide
case is not every combination of reset, configuration and order
recovery.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py healthy healthy
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py mutant negative
