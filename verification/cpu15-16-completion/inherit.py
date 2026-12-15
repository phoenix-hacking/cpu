"""Re-elaborate existing CPU15 scoreboards against both local release tops."""
from pathlib import Path
import os
import sys
import subprocess

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT/'cores/cpu15/verification/final'))
import run  # CPU15 canonical source lists

def build(cpu, profile, width):
    os.chdir(ROOT/'cores/cpu15')
    original = run.sources(('policy_consumers' if profile=='branch' else profile)+'-6')
    bench = Path(original[-1])
    folder = ROOT/f'cores/cpu{cpu}/obj_dir/graduation-{profile}-{width}'
    folder.mkdir(parents=True,exist_ok=True)
    core = ROOT/f'cores/cpu{cpu}'
    # Compile only the selected stage's RTL. Reuse platform models and
    # monitors from the parent. No changes to programs or checks.
    extras = original[len(Path('rtl.f').read_text().splitlines()):-1]
    text = bench.read_text().replace('cpu15_core #',f'cpu{cpu}_guarded_core #').replace('dut.', 'dut.core.')
    if 'cpu15_core #' in text or '_guarded_core #' not in text:
        raise ValueError('Unexpected instance')
    if profile == 'branch':
        text = text.replace(".prediction_enable_i(1'b1)",".prediction_enable_i(1'b0)")
        text = text.replace("before_consumer!=0?128:1","before_consumer!=0?128:72")
        text = text.replace("hold_ticks>=HOLD_CYCLES","hold_ticks>=delay_cycles")
        text = text.split('  initial begin\n    trace_enabled=')[0] + Path(__file__).with_name('branch.svh').read_text() + "endmodule\n"
    dest = folder/bench.name
    dest.write_text(text)
    args = ['verilator','--binary','--timing','--assert','--unroll-count','4','--coverage-user',
            '-Wno-PINMISSING','-I'+str(ROOT/'cores/cpu15'),'--output-split-cfuncs','500','--output-groups','48',
            '--output-groups-size','4194304','-j',os.environ.get('JOBS','3'),'-MAKEFLAGS','OPT_FAST=-O1 OPT_SLOW=-O0',
            '--top-module',bench.stem,'--Mdir',folder,'-o','sim','-f','rtl/release.f',
            *[Path(s).resolve() for s in extras],dest]
    if profile != 'policy_inherited':
        args += ['-GWIDTH='+str(width)]
    with (folder/'build.log').open('w') as out:
        subprocess.run(args, cwd=core, stdout=out, stderr=subprocess.STDOUT, check=True, timeout=1200)
    print('Built',folder)

if __name__=='__main__':
    build(int(sys.argv[1]),sys.argv[2],int(sys.argv[3]))
