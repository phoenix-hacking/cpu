"""Replay production combinational arbitration, with an inverted-age control."""
from pathlib import Path
import resource
import subprocess


def fragment(source, start, end):
    if source.count(start) != 1:
        raise ValueError(f'non-unique source boundary {start}')
    i = source.index(start)
    return source[i:source.index(end, i)]


def extract():
    backend = Path('rtl/cpu15_replay_backend.sv').read_text()
    top = Path('rtl/cpu15_core.sv').read_text()
    return ''.join((
        fragment(backend, '  always_comb begin\n    effective_replay_valid=', '  always_comb begin\n    value_use_count'),
        fragment(backend, '  always_comb begin : recovery_outputs', '  cpu14_completion_buffer #'),
        fragment(top, '  assign recover_valid_o=', '  cpu15_replay_backend #'),
        '  always_comb begin\n    head_d=head_q;count_d=ENTRIES;tail_d=head_q;removed=0;queue_d=queue_q;\n',
        fragment(backend,'    if(recover&&!flush_i&&!retire_flush)begin','    // This inherited fusion counter'),
        '  end\n'))


def run(negative):
    data = extract()
    folder = Path('obj_dir/final')/('reverse_age' if negative else 'priority')
    folder.mkdir(parents=True, exist_ok=True)
    if negative:
        key = 'queue_q[entry_index].token<redirect_token_o'
        if data.count(key) != 1:
            raise ValueError('age comparator missing')
        data = data.replace(key, key.replace('<','>'))
    (folder/'recovery.svh').write_text(data)
    with (folder/'build.log').open('w') as out:
        subprocess.run(['verilator','--binary','--assert','--timing','-j','2','--Mdir',folder,
                        '-I'+str(folder),'-o','sim','verification/final/cpu15_priority_tb.sv'],
                       stdout=out,stderr=subprocess.STDOUT,timeout=300,check=True)
    result = subprocess.run([folder/'sim'],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=120)
    (folder/'run.log').write_bytes(result.stdout)
    (folder/'rc').write_text(str(result.returncode))
    print(result.stdout.decode()[:250])
    if negative != bool(result.returncode) or (b'CPU15_PRIORITY_REDIRECT' if negative else
                                               b'CPU15_PRIORITY_PASS cases=983040') not in result.stdout:
        raise RuntimeError('arbitration result mismatch')


if __name__ == '__main__':
    resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    run(False)
    run(True)
