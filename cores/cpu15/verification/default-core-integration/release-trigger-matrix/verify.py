"""Check exact policy-trigger outcomes and native bins on the release candidate."""
import argparse,importlib.util,json,sys
from pathlib import Path
def main():
 c=argparse.ArgumentParser();c.add_argument('root',type=Path);c.add_argument('out',type=Path)
 c.add_argument('--width',action='append',type=int,choices=(4,6));a=c.parse_args()
 root=a.root.resolve(); path=root/'cores/cpu15/verification/policy-trigger/validate.py'
 spec=importlib.util.spec_from_file_location('cpu15_arch_trigger_validate',path)
 m=importlib.util.module_from_spec(spec);sys.modules[spec.name]=m;spec.loader.exec_module(m)
 inv=m.inventory(m.COVERAGE.read_text())
 runs=[]
 for w in a.width or (4,6):
  for s in (1,42):
   result=m.check_run(a.out/'recorded',w,s,inv)
   assert result['totals']['architectural_records']==976
   runs.append(result)
 print(json.dumps(runs,indent=2))
if __name__=='__main__':main()
