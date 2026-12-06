# Floating-point implementation and independent oracle

The authored DUT is [`cpu05_fp_pkg.sv`](../rtl/cpu05_fp_pkg.sv), with a thin combinational wrapper. Its operations use integer and packed bit vectors. It contains no host `real`, `shortreal`, C++ DPI arithmetic or call into the verification oracle.

This is a deliberately large educational arithmetic unit. An exact 4,352-bit intermediate with binary point 2,200 accommodates the finite binary32/binary64 exponent range for addition, multiplication and fused multiply-add before rounding. Division produces an extended quotient and a nonzero-remainder sticky bit. Square root uses an integer restoring algorithm and sticky remainder. Rounding occurs once at the final format boundary, with tininess detected after rounding. This construction makes numerical semantics inspectable; it does not provide a competitive synthesized FPU's timing, area or energy.

## External arithmetic evidence

The static files in [`vectors/fp/`](vectors/fp/) come from Berkeley TestFloat linked against Berkeley SoftFloat's **RISCV specialization**. These are independent upstream algorithms, not outputs obtained by running this RTL. The exact commits, generator executable SHA-256, argument lists, file SHA-256 values and row counts are recorded in [`manifest.json`](vectors/fp/manifest.json).

| Dependency | Pinned revision |
|---|---|
| [Berkeley SoftFloat](https://github.com/ucb-bar/berkeley-softfloat-3) | `7ba7965422693f5f45b41378481f25916673d3b1` |
| [Berkeley TestFloat](https://github.com/ucb-bar/berkeley-testfloat-3) | `a9c849f1b0eb0264b626d9686ffae167d996e3be` |

The corpus contains **17,856 rows in 36 files**. It covers F/D add, subtract, multiply, divide, square root, four fused-operation sign forms, signed/unsigned 32/64-bit integer conversions, cross-precision conversions, and comparisons. Arithmetic/conversion cases include RNE, RTZ, RDN, RUP and RMM. Each operation/rounding combination takes the first 96 level-1 structured/pseudorandom cases with seed 1; there is no rejection sampling against DUT behavior.

Each line contains ten hexadecimal fields:

```text
instruction operand_a operand_b operand_c integer_operand frm expected_value expected_flags integer_destination illegal
```

The packaging script sign-extends 32-bit integer results, NaN-boxes binary32 values and encodes the instruction. For the four fused opcodes it transforms operand signs algebraically so each uses the same externally computed fused result. It never computes an expected sum, product, quotient, root or conversion. The RISCV specialization matters: a different SoftFloat specialization can use different NaN and integer-conversion saturation policies.

The [TestFloat notice](vectors/fp/TESTFLOAT-LICENSE.txt) and [SoftFloat notice](vectors/fp/SOFTFLOAT-LICENSE.txt) accompany the corpus. The external C repositories are development-time golden-input generators; neither is linked into the simulator. RTL, active stimulus, passive checking and core architectural interpretation remain SystemVerilog.

## SV checking and scope

`cpu05_fp_tb` compares every corpus row against the RTL, including exact result bits, five flags, destination kind and legality. Additional hand-derived tests cover all ten FCLASS.D classes, malformed NaN boxing, FSGNJ variants, signed-zero min/max, quiet/signaling NaNs, raw integer moves, dynamic rounding at a halfway value and reserved rounding modes. Their expected constants do not invoke the DUT's helpers.

`cpu05_ref_pkg::fp_vectors` loads the same externally sourced corpus into an independent lookup keyed by instruction operation, operands and rounding mode. The whole-core program generator chooses entries from every operation family and all five rounding modes, then loads the operands through real FP/integer instructions. The retirement checker compares results and flags; CSR reads check accrued flags and ordering. FP sign manipulation, comparison, classification and moves additionally have independently written SV bit semantics.

The whole-core rounding programs also scan the pinned F32/F64 divide files for one overflow-plus-inexact (`fflags=5`), divide-by-zero (`8`) and invalid (`16`) row at each selected rounding mode. They load those exact operands through real instructions, execute the vector's instruction, read accrued flags and clear them before the next case. Missing classes are fatal during fixture construction. The expected result and flags still come from the separately generated corpus; the stimulus never uses the DUT result to choose or accept a row. These six additional cases per rounding program close the previously absent flag classes in CPU5 and the stages reusing this program package.

**The core oracle is bounded to that corpus for general FP arithmetic.** An unknown arithmetic input is a fatal missing-oracle error. It is never treated as correct by accepting the DUT value. This provides strong repeatable independent examples; it is not an unrestricted floating-point ISA simulator or exhaustive proof of IEEE arithmetic. Expand the corpus and the coverage plan together when adding random arithmetic operands.

## Recreate the corpus

Use the pinned repositories in sibling directories named `cpu5-softfloat` and `cpu5-testfloat`. Build SoftFloat's `build/Linux-x86_64-GCC` target with `SPECIALIZE_TYPE=RISCV`, then build TestFloat's `testfloat_gen` with `SOFTFLOAT_DIR=../../../cpu5-softfloat`.

```sh
python3 cores/cpu05/verification/generate-fp-vectors.py \
  --generator /path/to/cpu5-testfloat/build/Linux-x86_64-GCC/testfloat_gen \
  --softfloat /path/to/cpu5-softfloat \
  --testfloat /path/to/cpu5-testfloat
make fp-test CPU=5
make uvm CPU=5 TEST=cpu05_fp_test SEED=42
```

The generator binary hash can differ with the host compiler. The pinned upstream revisions, specialization, exact arguments and packaged row hashes make that distinction visible. The normal regression consumes the committed golden files without downloading or compiling the external C projects.
