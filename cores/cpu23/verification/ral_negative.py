"""Require the native UVM mirror to detect a dropped W1C prediction."""
import resource
import subprocess

resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
failure = subprocess.run(['obj_dir/uvm/sim', '+MUTATE_CQ_W1C'],
                         text=True, stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, timeout=60)
if (failure.returncode == 0 or 'UVM23_PASS' in failure.stdout or
        not any('Fatal' in line and 'RAL mismatch' in line for line in failure.stdout.splitlines())):
    raise RuntimeError(failure.stdout[-1000:])
print('MUTANT_REJECTED native_cqcsr checker=RAL mismatch')
