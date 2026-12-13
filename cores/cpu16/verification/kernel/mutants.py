"""Cold-boot two single-instruction changes in temporary copies of the Image."""
import hashlib
import json
from pathlib import Path
import re
import resource
import subprocess
import sys
import tempfile

FAULTS = {'increment': 'K9_REGISTER step=0 outgoing=1 word=33',
          'save-source': 'K9_SAVED_BYTE step=0 off=0'}


def inject(data, start, name):
    # Locate vadd.vi v8,v8,1 and the first vse8.v v0 in the linked probe.
    # The store's integer base register is allocated by the compiler.
    matches = []
    for pos in range(start, start+2048, 2):
        op = int.from_bytes(data[pos:pos+4], 'little')
        if name == 'increment' and op == 0x0280b457:
            matches.append((pos, op, 0x02813457))  # add 2 instead of 1
        if name == 'save-source' and (op & ~(31 << 15)) == 0x02000027:
            matches.append((pos, op, op | (8 << 7)))  # duplicate the v8 group
    if len(matches) != 1:
        raise ValueError('Unexpected kernel mutation site '+name)
    pos, before, after = matches[0]
    data[pos:pos+4] = after.to_bytes(4, 'little')
    return dict(offset=pos, before=f'{before:08x}', after=f'{after:08x}')


def run(guest, name):
    obj = guest/'build'
    symbols = json.loads((obj/'symbols.json').read_text())
    start = int(symbols['cpu16_probe'], 16)-int(symbols['_start'], 16)
    source = (obj/'arch/riscv/boot/Image').read_bytes()
    data = bytearray(source)
    receipt = inject(data, start, name)
    receipt['image_sha256'] = hashlib.sha256(source).hexdigest()
    receipt['mutant_sha256'] = hashlib.sha256(data).hexdigest()
    with tempfile.TemporaryDirectory(prefix='cpu16-v009-') as tmp:
        folder = Path(tmp)
        dest = folder/'arch/riscv/boot/Image'
        dest.parent.mkdir(parents=True)
        dest.write_bytes(data)
        for path in ('System.map', 'cpu16.dtb'):
            (folder/path).symlink_to(obj/path)
        args = subprocess.check_output([sys.executable, 'verification/kernel/image.py', folder],
                                       text=True).split()
        raw = folder/'events.raw'
        log = subprocess.check_output(['obj_dir/kernel-4/sim', f'+IMAGE={folder}/cpu16.hex',
                                       f'+LOG={raw}', *args], text=True, timeout=1500)
        if log.count('K9_BOOT_PASS') != 1:
            raise ValueError('Mutant did not complete the kernel probe')
        check = subprocess.run(['obj_dir/kernel-check/sim', f'+LOG={raw}',
                                '+BUFFERS='+symbols['cpu16_images'],
                                f'+verilator+coverage+file+{folder}/coverage.dat'],
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=60)
        first = next((s for s in check.stdout.splitlines() if re.search('%(Error|Fatal)', s)), '')
        if (not check.returncode or 'K9_CHECK_PASS' in check.stdout or '%Fatal' not in first or
                not re.search(': '+re.escape(FAULTS[name])+r'( |$)', first)):
            raise ValueError('Wrong mutant result '+name+' '+first)
        receipt['failure'] = first
        receipt['boot'] = next(s for s in log.splitlines() if s.startswith('K9_BOOT_PASS'))
    print(name, first)
    (Path('obj_dir/kernel-4')/(name+'.json')).write_text(json.dumps(receipt, sort_keys=True)+'\n')


if __name__ == '__main__':
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    run(Path(sys.argv[1]).resolve(), sys.argv[2])
