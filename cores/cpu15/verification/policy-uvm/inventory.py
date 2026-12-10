#!/usr/bin/env python3
"""Declared native-bin identities from preserved groups and new UVM/reset declarations."""
import argparse,json
from pathlib import Path
BASE=Path(__file__).resolve().parent
ROOT=BASE.parents[3]
def expected():
    old=json.loads((ROOT/'cores/cpu15/verification/wave3/coverage-inventory.json').read_text())['builds']
    prefix=BASE.relative_to(ROOT).as_posix()+'/'
    builds={}
    uvm=prefix+'cpu15_policy_uvm_pkg.sv::cpu15_policy_uvm_pkg::policy_coverage::'
    ordinary=[uvm+'architecture_cg.instruction.legal['+str(i)+']' for i in range(5)]
    ordinary += [uvm+'architecture_cg.mode.'+x for x in ('user_mode','supervisor_mode','machine_mode')]
    ordinary += [uvm+'profile_cg.completed.legal['+str(i)+']' for i in range(10)]
    ordinary += [uvm+'csr_cg.form.'+x for x in ('rw','rs','rc','rwi','rsi','rci')]
    illegal=[uvm+x+'.invalid' for x in ('architecture_cg.instruction','architecture_cg.mode','profile_cg.completed','csr_cg.form')]
    for width in (4,6):
        builds['uvm-'+str(width)]={'ordinary':sorted(ordinary),'ignore':[],'illegal':sorted(illegal)}
        src='cores/cpu15/verification/wave3/cpu15_runahead_disabled_inherited_tb.sv'
        dst=prefix+'cpu15_policy_inherited_tb.sv'
        groups={kind:sorted(key.replace(src,dst).replace('cpu15_runahead_disabled_inherited_tb#(6,16)',
          'cpu15_policy_inherited_tb#('+str(width)+',16)') for key in names)
          for kind,names in old['inherited-disabled'].items()}
        reset=dst+'::cpu15_policy_inherited_tb#('+str(width)+',16).policy_reset_cg.completed.'
        groups['ordinary']=sorted(groups['ordinary']+[reset+'cells['+str(i)+']' for i in range(38)])
        groups['illegal']=sorted(groups['illegal']+[reset+'invalid'])
        builds['inherited-'+str(width)]=groups
    builds['policy-fault']=builds['uvm-6']
    consumers=prefix+'cpu15_policy_consumers_tb.sv::cpu15_policy_consumers_tb#(6,16).matrix_cg.observed_consumer_timing.'
    builds['consumers-6']={'ordinary':[consumers+'cells['+str(i)+']' for i in range(16)],'ignore':[],'illegal':[consumers+'invalid']}
    builds['consumers-6']['ordinary'].sort()
    builds['probes-6']=old['inherited-prediction-6']
    return {'schema_version':1,'cpu':15,'scope':'policy_core_architectural_uvm_and_finite_inherited_programs','builds':builds}
if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--check',action='store_true');args=parser.parse_args()
    path=BASE/'coverage-inventory.json';result=expected()
    if args.check:
        if json.loads(path.read_text())!=result:raise SystemExit('Changed declared native bin identities')
    else:path.write_text(json.dumps(result,indent=2)+'\n')
