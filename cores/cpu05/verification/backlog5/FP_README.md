# CPU5 unrestricted floating-point verification

The independent `cpu05_fp_reference_pkg` implements all supported F/D arithmetic,
fused arithmetic, square root, comparisons, classification, sign injection,
integer/precision conversions and raw moves using SystemVerilog bit vectors.
It accepts every input bit pattern, including malformed single-precision boxing.
It calls no DUT helper and uses no real/shortreal, DPI arithmetic or corpus lookup.

The production FPU uses a 4,352-bit fixed-point accumulator. This reference uses
an exponent-tracked 256-bit significand for sums/products, exact rational
quotient/remainder comparisons for division and integer candidate-square
comparisons for square root. The sliding add path retains 240 significant bits
and jams discarded low bits. Cancellation that can affect the final 53 bits is
exact because each input has at most 106 significant bits; distant terms cannot
cancel leading significand bits. A nonzero jam preserves whether a distant
term moves an exact/tie boundary up or down. Rounding uses exact/midpoint/greater
classification and the selected sign/mode. Tininess is tested after rounding.

## Independent qualification and complete finite cross

A separately authored Python integer/rational implementation is used only to
construct and revalidate witnesses. Both models are independently compared with
all 17,856 committed Berkeley SoftFloat/TestFloat rows. The active simulator
checker is SV. A further 5,000 arbitrary raw-operand executions are computed by
the SV algorithm without looking up expected results.

The required semantic cross is enumerated before executing the DUT:

- 29 operation categories, with four FMA sign variants separate;
- binary32 and binary64;
- active operand classes: negative/positive normal, subnormal, zero and infinity,
plus signaling/quiet NaNs; unused operands are explicitly absent;
- every reachable five-bit exception-flag combination.

`allowed_flags()` contains mathematical reachability rules, independent of DUT
observations. They derive from finite exponent bounds, exact representation,
exception precedence, sign-aware cancellation and after-rounding tininess.
Each required cell has a stored exact rational witness and independent expected
bits. The 12,302 defined cells all execute and produce matching results/flags.
All other flag combinations are excluded explicitly by that enumerator. For
example, ordinary equal-precision addition/subtraction cannot produce inexact
subnormal results: a tiny exact sum is an integer multiple of the minimum
subnormal. Underflow therefore cannot accompany those operations. Infinity/NaN
precedence, divide-by-zero and integer-conversion saturation have separate rules.

Integer-source conversion/move cases use ten explicitly enumerated raw integer
boundary values: zero, one, all ones, signed 32/64 extrema, unsigned 32 maximum,
2^53 + 1 and a mixed-bit 64-bit value. These are integer boundary categories, not
floating-point classifications of an integer bit pattern. Unrestricted random
checks additionally exercise arbitrary 64-bit integer operands.

## Architectural integration

A generated test-only copy of the original independent architectural model
replaces exactly the bounded `fp_vectors.lookup` body with the new SV algorithm.
Its other decode, byte-memory, CSR and retirement checks remain unchanged.
The generator reconstructs this copy during archive checking and rejects any
additional adaptation. Production RTL and earlier source-bound evidence remain
unchanged.

All 12,302 witnesses execute as actual instructions in the production CPU5 core
and L2, first with zero external latency and then with independently randomized
backpressure/delays up to 17 cycles. Actual integer/FP loads, instructions and CSR
reads carry the operands, result and accrued flags. Static and dynamic rounding
selection alternate. Each retirement and relevant CSR state is checked by the
independent model, with separate transaction identity/byte-memory checks.

Three deliberately failing controls corrupt the SV expected result, clear the
production FPU's inexact flag in an isolated RTL copy, or corrupt the actual-core
retirement flags. Each must terminate only at its named independent checker.
A repaired production replay completes the full unit matrix again. Negative
runs never contribute functional coverage.

## Reproduction

```sh
python3 tools/cpu05-backlog5-fp-model.py
python3 tools/cpu05-backlog5-fp.py run --verilator /path/to/verilator --jobs 1
python3 tools/cpu05-backlog5-fp.py check
python3 tools/cpu05-backlog5-fp.py self-test
```

The source-derived report retains source/binary hashes, exact build/run commands,
raw observations, expected failure identities and the complete witness manifest.
`check`/`self-test` require Python and committed files only. This closes the
specified finite numerical class/flag cross and provides unrestricted independent
algorithms; it is not an exhaustive proof over every F/D bit-pattern combination
or a physical FPU timing/area qualification.
