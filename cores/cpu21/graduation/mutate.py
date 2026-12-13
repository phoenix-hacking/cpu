"""A control only counts when its designated monitor fires on the mutated DUT."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile

G = Path('graduation')
SOURCES = (G/'rtl.f').read_text().splitlines()
BANK = [p for p in SOURCES if p in Path('rtl.f').read_text().splitlines() or
        (p.startswith('rtl/mesh/') and not p.endswith('_arb.sv'))] + [
    f'graduation/rtl/cpu21_smp_{s}.sv' for s in ('net_pkg', 'pointer', 'full_bank')]
VM = [f'graduation/rtl/cpu21_smp_{s}.sv' for s in ('vm_pkg', 'l2_tlb', 'ptw_cluster')]
HOME = SOURCES[:-1]
CASES = [
    (HOME, 'cpu21_smp_sc_tb', '.free_i(state==FREE && !(rx_i[0] && take_o[0] && sc_miss))',
     '.free_i(state==FREE)', 'G21_SC_OVERLAP'),
    (BANK, 'cpu21_bank_tb', '{high[w],meta[w].tag}==key', 'meta[w].tag==key[3:0]', 'B21_ALIAS'),
    (BANK, 'cpu21_bank_tb', 'EVICT: if(mem_ready_i) phase<=WAIT_WB;',
     'EVICT: if(mem_ready_i) phase<=FETCH;', 'B21_EARLY'),
    (BANK, 'cpu21_smp_claim_tb', '.busy_i(accept_i)', '.busy_i(!free_i || accept_i)', 'G21_PHANTOM_CLAIM'),
    (VM, 'cpu21_smp_vm_tb', 'wire stale=snapshot[h]!=generation || wrapped[h];',
     'wire stale=wrapped[h];', 'VM_REVOKED_READ')
]


def reject(verilator, files, top, needle, replacement, reason):
    with tempfile.TemporaryDirectory(dir='obj_dir') as tmp:
        root = Path(tmp)
        src = Path(files[-1])
        bad = root/src.name
        text = src.read_text()
        if text.count(needle) != 1:
            raise ValueError(f'ambiguous mutation in {src}')
        bad.write_text(text.replace(needle, replacement))
        build = subprocess.run([verilator, '--binary', '--assert', '--timing', '-j', '1',
                                '-MAKEFLAGS', 'OPT_FAST=-O0 OPT_SLOW=-O0', '--top-module', top,
                                *files[:-1], bad, G/'tb'/(top+'.sv'), '--Mdir', root/'build', '-o', 'sim'],
                               text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        if build.returncode:
            raise ValueError(build.stdout[-1000:])
        run = subprocess.run([root/'build/sim', '+SEED=20'], text=True, timeout=60,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        failure = next((s for s in run.stdout.splitlines() if '%Fatal:' in s), '')
        monitor = 'cpu21_smp_full_bank' if reason == 'G21_PHANTOM_CLAIM' else top
        if not run.returncode or not failure.endswith(': '+reason) or monitor+'.sv' not in failure:
            raise ValueError(run.stdout[-800:])
        print(failure, flush=True)
        return failure


if __name__ == '__main__':
    Path('obj_dir').mkdir(exist_ok=True)
    result = [reject(sys.argv[1], *case) for case in CASES]
    Path('obj_dir/g21-controls.json').write_text(json.dumps(result)+'\n')
