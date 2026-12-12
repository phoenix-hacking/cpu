"""Exhaust each backend's queue-index helper as an SV constant function."""
import argparse
import re
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# This harness is only elaborated. The reference modulo never enters rtl.f.
HARNESS = r"""
module queue_case #(parameter int ENTRIES = 8);
  FUNCTION_UNDER_TEST

  function automatic bit matches_reference();
    for (int head = 0; head < ENTRIES; head++) begin
      for (int advance = 0; advance <= ENTRIES; advance++) begin
        if (age_slot(head, advance) !== (head + advance) % ENTRIES)
          return 1'b0;
      end
    end
    return 1'b1;
  endfunction

  if (!matches_reference()) begin : mismatch
    $error("QUEUE_WRAP_MISMATCH depth=%0d", ENTRIES);
  end
endmodule

module queue_check;
  for (genvar depth = 1; depth <= 32; depth++) begin : capacities
    queue_case #(.ENTRIES(depth)) check_depth();
  end
endmodule
"""


def elaborate(verilator, path, function, negative=False):
    path.write_text(HARNESS.replace('FUNCTION_UNDER_TEST', function))
    cmd = [verilator, '--lint-only', '--top-module', 'queue_check', path]
    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if negative:
        if not proc.returncode or 'QUEUE_WRAP_MISMATCH' not in proc.stdout:
            raise ValueError('Elaborator failed to reject a broken wrap function')
    elif proc.returncode:
        raise ValueError(proc.stdout)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--verilator', default='verilator')
    parser.add_argument('--cpu', type=int, choices=range(10, 15), required=True)
    args = parser.parse_args()
    stage = ROOT / 'cores' / f'cpu{args.cpu:02}'
    sources = sorted((stage / 'rtl').glob('*_backend.sv'))
    if len(sources) != (3 if args.cpu == 14 else 1):
        raise ValueError(f'Review queue implementation inventory for {stage.name}')
    with tempfile.TemporaryDirectory() as work:
        path = Path(work) / 'queue_check.sv'
        # A full-queue advance to exactly ENTRIES exposes a strict comparison.
        elaborate(args.verilator, path, """
          function automatic int age_slot(input int head, input int distance);
            int sum;
            sum = head + distance;
            return (sum > ENTRIES) ? sum - ENTRIES : sum;
          endfunction""", negative=True)
        for src in sources:
            text = subprocess.check_output([args.verilator, '-DSYNTHESIS', '-E', '-P', src], text=True)
            functions = re.findall(r'\bfunction\s+automatic\s+int\s+age_slot\b.*?\bendfunction\b', text, re.S)
            if len(functions) != 1:
                raise ValueError(f'Expected a single age_slot function in {src}')
            elaborate(args.verilator, path, functions[0])
            pairs = sum(depth * (depth + 1) for depth in range(1, 33))
            print(f'PASS {stage.name}/{src.name} queue depths 1..32, {pairs} head/advance pairs')


if __name__ == '__main__':
    main()
