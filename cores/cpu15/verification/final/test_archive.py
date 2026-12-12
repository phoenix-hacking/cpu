"""Validate the archive, then ensure plausible edits cannot pass its checks."""
from collections import Counter
import os

from audit import check_run
import negatives
from run import ROOT, validate

os.chdir(ROOT)
raw = validate()


def reject(label, f):
    try:
        f()
    except ValueError:
        return
    raise AssertionError('accepted corrupt '+label)


def corrupt(profile, suffix, old, new):
    key = profile+'/1'
    text = raw[key+suffix]
    if old not in text:
        raise AssertionError('missing test anchor '+old)
    edited = text.replace(old,new,1)
    reject(profile,lambda: check_run(key,edited if suffix=='.log' else raw[key+'.log'],
                                    edited if suffix=='.dat' else raw[key+'.dat'],Counter()))


corrupt('reset_matrix-w4','.log','scenario=0 state=1 pending=1','scenario=0 state=1 pending=0')
corrupt('policy_consumers-4','.log','case=8 kind=0','case=8 kind=1')
corrupt('policy_trigger-6','.log','target=1 physical_state=1','target=1 physical_state=2')
corrupt('adapter_pressure-4','.log','demand_latency=5 bound=33','demand_latency=34 bound=33')
corrupt('explorer_completion-all','.log','coordinates=0,0,0,0 ','coordinates=0,0,0,1 ')
corrupt('explorer_completion-all','.dat',"cells[0]' 1\n","cells[0]' 0\n")
corrupt('confidence-e1t3','.log','threshold=3','threshold=1')
corrupt('context-standalone','.log','fault_cells=96','fault_cells=95')
corrupt('older_store_fence-6c1','.log','changed=1 admitted=1 replay=1','changed=1 admitted=1 replay=0')
control = raw['negative/update_on_squash/reject.log']
reject('wrong checker',lambda: negatives.validate('update_on_squash',control.replace(
    'CPU15_EXACT_TRAIN_KILLED','CPU15_OTHER'),1))
reject('zero return code',lambda: negatives.validate('update_on_squash',control,0))
print('CPU15 archive rejected all 11 corruptions')
