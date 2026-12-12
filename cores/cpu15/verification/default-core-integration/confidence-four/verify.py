"""Apply the archived independent checker contract to actual four-wide re-elaborations."""
import argparse,importlib.util,json,sys
from pathlib import Path
def main():
    cli=argparse.ArgumentParser()
    cli.add_argument('root',type=Path);cli.add_argument('output',type=Path);cli.add_argument('name',nargs='*')
    a=cli.parse_args();repo=a.root.resolve()
    folder=repo/'cores/cpu15/verification/confidence'
    spec=importlib.util.spec_from_file_location('archived_cpu15_confidence_runner',folder/'run.py')
    m=importlib.util.module_from_spec(spec);sys.modules[spec.name]=m;spec.loader.exec_module(m)
    conf=json.loads((folder/'sources.json').read_text())
    for row in conf['configurations']:row['parameters']['WIDTH']=4
    runs=m.runs(conf)
    if a.name:runs=[(n,s) for n,s in runs if n in a.name]
    assert runs
    out=[]
    for n,seed in runs:
        f=a.output/n/f'seed-{seed}'
        rc=int(f.with_suffix('.exit').read_text())
        assert rc in ((1,134) if n=='wrap-negative' else (0,)),(n,seed,rc)
        out.append({'name':n,'seed':seed,'width':4,'exit':rc,'outcome':m.outcome(f.with_suffix('.log').read_text(),n,seed,conf)})
    print(json.dumps(out,indent=2))
if __name__=='__main__':main()
