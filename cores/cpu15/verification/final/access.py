"""Actual replay controller and exact CPU policy / LSQ observation cones."""
from pathlib import Path
import subprocess
import resource
from priority import fragment


def extract():
    lsq = Path('rtl/standalone/cpu15_lsq.sv').read_text()
    top = Path('rtl/cpu15_core.sv').read_text()
    return ''.join((
        fragment(top,'  assign policy_effective_privilege=', '  always_comb begin\n    policy_debug_o='),
        fragment(lsq,'  typedef struct packed {\n    logic valid,store,va_valid', '  int unsigned search_cursor_q'),
        fragment(lsq,'  function automatic logic cacheable(', '  assign translate_valid_o='),
        fragment(lsq,'  logic[63:0] violation_store,violation_pc;', '  always_comb begin : transition')))


def run(negative):
    folder = Path('obj_dir/final')/('drop_domain' if negative else 'access')
    folder.mkdir(parents=True,exist_ok=True)
    (folder/'access.svh').write_text(extract())
    files = Path('rtl.f').read_text().splitlines()
    if negative:
        src = Path('rtl/cpu15_value_predictor.sv')
        old = 'domain_q[lookup_index] == lookup_domain_i'
        if src.read_text().count(old)!=1:
            raise ValueError('unexpected domain compare')
        changed = folder/src.name
        changed.write_text(src.read_text().replace(old,"1'b1"))
        files[files.index(str(src))]=str(changed)
    with (folder/'build.log').open('w') as out:
        subprocess.run(['verilator','--binary','--timing','--assert','--top-module','cpu15_access_tb',
                        '-I'+str(folder),'-j','2','--Mdir',folder,'-o','sim',*files,
                        'verification/final/cpu15_access_tb.sv'],stdout=out,stderr=subprocess.STDOUT,check=True)
    result = subprocess.run([folder/'sim'],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=120)
    (folder/'run.log').write_bytes(result.stdout)
    (folder/'rc').write_text(str(result.returncode))
    print(result.stdout.decode()[-440:])
    if negative!=bool(result.returncode) or (b'CPU15_DOMAIN_TAG' if negative else b'CPU15_ACCESS_PASS') not in result.stdout:
        raise ValueError('policy checker')


if __name__=='__main__':
    resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    run(False)
    run(True)
