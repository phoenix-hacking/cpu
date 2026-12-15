"""Match the release simulation source set to Verilator's per-build input stamps."""
import argparse
import hashlib
import json
from pathlib import Path

ROOT=Path(__file__).resolve().parents[2]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def profiles(n):
    for width in (4,6):
        for test in ['boot','limit','branch' if n==15 else 'vector']:
            yield test,width
    yield 'retained_trigger_prediction',6
    yield 'policy_inherited',6


def manifest(n):
    core=ROOT/f'cores/cpu{n}'
    result={}
    for profile,width in profiles(n):
        folder=core/f'obj_dir/graduation-{profile}-{width}'
        meta,=folder.glob('*__verFiles.dat')
        lines=meta.read_text().splitlines()
        options=next(s.split('"')[1].split() for s in lines if s.startswith('C '))
        required={'--binary','--timing','--assert'}
        if profile!='policy_inherited':
            required.add(f'-GWIDTH={width}')
        if not required.issubset(options) or '-DSYNTHESIS' in options or \
           ('-DSMALL_LIMIT' in options)!=(profile=='limit'):
            raise ValueError('Incorrect build profile '+folder.name)
        inputs={}
        for line in lines:
            if not line.startswith('S '):
                continue
            name=line.split('"')[-2]
            if not name.endswith(('.sv','.svh','.f')) or name.endswith('/verilated_std.sv'):
                continue
            # The original build list was moved verbatim below rtl/ to
            # keep it separate from the archived wave's root-level lists.
            path=(core/('rtl/release.f' if name=='release.f' else name)).resolve()
            fields=line.split()
            stamp=int(fields[5])*10**9+int(fields[6])
            if (path.stat().st_size,path.stat().st_mtime_ns)!=(int(fields[1]),stamp):
                raise ValueError('Rebuild after changes to '+str(path))
            key=('generated/'+path.name if path.is_relative_to(folder) else str(path.relative_to(ROOT)))
            inputs[key]=digest(path)
        result[f'{profile}-{width}']=inputs
    common=set.intersection(*(set(v) for v in result.values()))
    shared={}
    for name in sorted(common):
        values={v.pop(name) for v in result.values()}
        if len(values)!=1:
            raise ValueError('Inconsistent stage sources')
        shared[name]=values.pop()
    return {'common':shared,'profiles':result}


if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('output',type=Path)
    args=parser.parse_args()
    data={str(n):manifest(n) for n in (15,16)}
    args.output.write_text(json.dumps(data,sort_keys=True,indent=2)+'\n')
