"""Compose the selected production decisions at the recovery request boundary."""
from pathlib import Path
import sys
import subprocess
import resource

G = Path(__file__).resolve().parent
sys.path.insert(0, str(G.parent/'final'))
import priority


def extract():
    b = Path('rtl/cpu15_replay_backend.sv').read_text()
    c = Path('rtl/cpu15_core.sv').read_text()
    s = Path('rtl/standalone/cpu15_policy_service.sv').read_text()
    f = Path('rtl/cpu14_frontend.sv').read_text()
    # WIDTH=1 retirement projection. Only a faulting head may retire here,
    # with no normal retirement prefix on this edge. Keep the real plan gate.
    eligible = priority.fragment(b,'    retire_plan=0;slot=0;', '      retire_plan=1;prefix=')
    return ''.join([
        '  always_comb begin\n    int slot;logic prefix,blocked,r,training_observation;\n',
        eligible, '      retire_plan=1;\n    end\n  end\n',
        priority.fragment(b,'  always_comb begin : completion_selection','  always_comb begin : selective_inputs'),
        '  always_comb begin\n', priority.fragment(s,'    redirect_valid_o=(retire_i[0]', '  end\n').replace("redirect_valid_o","service_redirect").replace("redirect_pc_o","service_pc"),
        '  end\n  always_comb begin\n',
        priority.fragment(f,'    interrupt_offer=irq_drain_q', '\n'), '\n  end\n',
        priority.fragment(c,'  assign ra_trigger=ra_trigger_q', '\n'),
        '\n  always_ff @(posedge clk) begin\n',
        priority.fragment(c,'      ra_trigger_q<=ra_active', '      if(ra_candidate)'),
        '  end\n', priority.extract()])


def run(mutate=False):
    d=Path('obj_dir/graduation')/('rearm' if mutate else 'coincidence')
    d.mkdir(parents=True,exist_ok=True)
    src=extract()
    if mutate:
        anchor='ra_trigger_q<=ra_active&&!ra_restore&&'
        if src.count(anchor)!=1:
            raise ValueError(anchor)
        src=src.replace(anchor, 'ra_trigger_q<=')
    (d/'coincident.svh').write_text(src)
    with (d/'build.log').open('w') as out:
        subprocess.run(['verilator','--binary','--timing','--assert','-j','2','-I'+str(d),
                        '--Mdir',d,'-o','sim',G/'cpu15_coincidence_tb.sv'],stdout=out,stderr=subprocess.STDOUT,check=True)
    proc=subprocess.run([d/'sim'],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=120)
    (d/'run.log').write_text(proc.stdout)
    (d/'rc').write_text(str(proc.returncode))
    expected='CPU15_LATE_REARM' if mutate else 'CPU15_COINCIDENCE_PASS'
    if bool(proc.returncode)!=mutate or expected not in proc.stdout:
        raise ValueError(proc.stdout[-500:])
    print(proc.stdout[:260])


if __name__=='__main__':
    resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    run()
    run(True)
