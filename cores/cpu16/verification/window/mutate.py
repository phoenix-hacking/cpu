"""Inject single faults into a temporary CPU16 window and check first failures."""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

STAGE = Path(__file__).resolve().parents[2]
WINDOW = 'rtl/cpu16_window.sv'
BANK = 'rtl/cpu16_versions.sv'
RECIPE = 'verification/window/tests.mk'
SOURCES = ('rtl.f', *(STAGE/'rtl.f').read_text().splitlines(), 'rtl/scalar/cpu05_pkg.sv',
           'rtl/scalar/rv64_execute.sv', WINDOW, BANK, 'tb/cpu16_window_tb.sv')
# Mutate a single expression at a time. The unperturbed control must
# reproduce the corresponding production run before any negative counts.
FAULTS = {
    'READ_ROW': (BANK, 'raddr[bank] = row;', 'raddr[bank] = row ^ RW\'($test$plusargs("READ_ROW"));',
                 'WINDOW_READ_DATA'),
    'LOSE_HIGH': (WINDOW, "active & (scalar_q ? PORTS'(1) : '1)",
                  """active & (scalar_q || $test$plusargs("LOSE_HIGH") ? PORTS'(1) : '1)""",
                  'WINDOW_COMMIT_BYTE'),
    'REPEAT': (WINDOW, 'SAVE: begin\n          pending_q <= pending_q & ~grant;',
               """SAVE: begin
          pending_q <= $test$plusargs("REPEAT") ? pending_q : pending_q & ~grant;""",
               'WINDOW_PORT'),
    'SIGN': (WINDOW, 'if (!parent_q.insn[26])',
             'if (!parent_q.insn[26] || $test$plusargs("SIGN"))', 'WINDOW_WRITE_DATA'),
    'OLD_EPOCH': (WINDOW, 'resolve_epoch_i == parent_q.epoch',
                  '(resolve_epoch_i == parent_q.epoch || $test$plusargs("OLD_EPOCH"))',
                  'WINDOW_RESOLUTION'),
    'BYPASS': (WINDOW, 'bypass_q <= fp_bits[31:0];',
               """bypass_q <= fp_bits[31:0] ^ 32'($test$plusargs("BYPASS"));""", 'WINDOW_ANCESTRY'),
    'STICKY': (WINDOW, "        c_result_q <= '0;\n        bypass_q",
               """        if (!$test$plusargs("STICKY")) c_result_q <= '0;
        bypass_q""", 'WINDOW_REVOKE'),
    'EARLY': (WINDOW, 'paired_q ? RESOLVE : START_COPY',
              'paired_q && !$test$plusargs("EARLY") ? RESOLVE : START_COPY', 'WINDOW_EARLY_WRITE'),
    'GRANDCHILD': (WINDOW, "        leaf_result_q <= '0;\n        pending_q",
                   """        if (!$test$plusargs("GRANDCHILD")) leaf_result_q <= '0;
        pending_q""", 'WINDOW_REVOKE'),
    'SCALAR': (WINDOW, 'c_result_q.rd <= child_q.insn[11:7];',
               'c_result_q.rd <= $test$plusargs("SCALAR") ? 0 : child_q.insn[11:7];',
               'WINDOW_COMPLETION'),
}


def run(verilator, jobs, control):
    failures = {}
    with tempfile.TemporaryDirectory(prefix='cpu16-window-') as tmp:
        stage = Path(tmp)
        for relative in (*SOURCES, RECIPE):
            (stage/relative).parent.mkdir(exist_ok=True, parents=True)
            shutil.copyfile(STAGE/relative, stage/relative)
        for key, (file, old, new, _) in FAULTS.items():
            source = (stage/file).read_text()
            if source.count(old) != 1:
                raise ValueError(f'Changed mutation site {key}')
            (stage/file).write_text(source.replace(old, new))
        subprocess.run(['make', '-f', RECIPE, 'build', f'JOBS={jobs}', 'LANES=4',
                        'BANKS=1', f'VERILATOR={verilator}'], cwd=stage, check=True)
        sim = ['obj_dir/window-4-1/sim', '+SEED=1']
        baseline = subprocess.check_output(sim, cwd=stage, text=True, timeout=120)
        if [s for s in baseline.splitlines() if s.startswith('WINDOW_')] != control:
            raise ValueError('Mutation control differs from unmodified run')
        for key, (_, _, _, marker) in FAULTS.items():
            fault = subprocess.run([*sim, '+'+key], cwd=stage, text=True, timeout=120,
                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            first = next((s for s in fault.stdout.splitlines() if re.search('%(Error|Fatal)', s)), '')
            if (not fault.returncode or 'WINDOW_PASS' in fault.stdout or '%Fatal' not in first or
                    not re.search(': '+marker+r'( |$)', first)):
                raise ValueError(f'{key}: expected {marker}, got {first or fault.stdout[-400:]}')
            failures[key] = first
            print(key, first, flush=True)
    return failures
