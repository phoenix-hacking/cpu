import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

parser=argparse.ArgumentParser()
parser.add_argument('--backend',type=Path,required=True)
parser.add_argument('--control',type=Path,required=True)
parser.add_argument('--solver',required=True)
parser.add_argument('--out',type=Path,required=True)
a=parser.parse_args()
a.out.mkdir(parents=True,exist_ok=True)
b,c=a.backend.read_text(),a.control.read_text()
def need(text,n):
    if n not in text:raise ValueError(f'Changed source relation: {n}')
need(b,'assert(queue_q[age_slot(head_q,age)].valid==(age<int\'(count_q)))')
need(b,'if(count_q!=0&&queue_q[head_q].valid)begin')
need(b,'prediction_head.owner.token=queue_q[head_q].token;')
need(b,'.head_i(prediction_head),.memory_candidate_i(value_prediction_candidate_i),')
need(b,"queue_q[head_q].uop.insn[6:0]==7'h03")
need(b,"queue_q[head_q].uop.insn[14:12]==3")
gate=re.search(r'assign alloc_valid=(.*?);',c,re.S)[1]
pieces=' '.join(gate.split())
need(pieces,'head_i.valid&&head_i.eligible&&!head_i.done&&')
need(pieces,'memory_candidate_i.valid&&memory_candidate_i.token==head_i.owner.token&&')
need(pieces,'memory_candidate_i.pc==head_i.pc&&lookup_valid_q&&lookup_owner_q==head_i.owner&&')
need(c,'assign admitted=alloc_valid&&alloc_ready;')
need(c,'assign order_valid=active_q&&order_valid_i&&order_token_i==owner_q.token')
need(c,'!offered_failure&&!order_failure));')
# Age order is an explicit premise; this is a cone proof and not a proof of
# the full sequential ROB. Identity checks for PC and stored lookup owner and
# the remaining conjunctions can only narrow admission. Model them together
# as eligibility, a symbolic Boolean independent of the observed allocation.
results=[]
for size in (16,32):
    for scenario in ('unresolved-older','eligible-head','removed-owner-check'):
        N=size
        lines=['(set-logic QF_BV)',
               '(declare-fun gate () Bool)','(declare-fun memory-valid () Bool)',
               '(declare-fun selected () (_ BitVec 6))','(declare-fun candidate-token () (_ BitVec 64))',
               '(declare-fun count () (_ BitVec 6))',
               '(assert (bvult selected count))','(assert (bvult #b000000 count))',
               f'(assert (bvule count #b{N:06b}))','(assert gate)','(assert memory-valid)']
        for i in range(N):
            lines.extend([f'(declare-fun t{i} () (_ BitVec 64))',f'(declare-fun old-serial{i} () Bool)'])
        for i in range(N-1):
            lines.append(f'(assert (=> (bvult #b{i+1:06b} count) (bvult t{i} t{i+1})))')
        for i in range(N):
            lines.append(f'(assert (=> (= selected #b{i:06b}) (= candidate-token t{i})))')
        if scenario!='removed-owner-check':
            lines.append('(assert (= candidate-token t0))')
        if scenario in ('removed-owner-check','unresolved-older'):
            older=['(and (bvult #b'+f'{i:06b}'+' selected) old-serial'+str(i)+')' for i in range(N)]
            lines.append('(assert (or '+' '.join(older)+'))')
        else:
            lines.append('(assert (= selected #b000000))')
        lines.append('(check-sat)')
        query=a.out/f'{size}-{scenario}.smt2'
        query.write_text('\n'.join(lines)+'\n')
        stdout=subprocess.check_output([a.solver,str(query)],text=True).strip()
        want='unsat' if scenario=='unresolved-older' else 'sat'
        assert stdout==want,(scenario,stdout)
        results.append({'entries':N,'case':scenario,'verdict':stdout,'query_sha256':hashlib.sha256(query.read_bytes()).hexdigest()})
r={'scope':'conditional ROB-head token admission cone, not a sequential queue proof or global memory ordering qualification',
   'premise':'Visible valid ROB prefix is age-ordered with nonwrapping tokens. Older-serial means an entry still in that ROB, not an already retired store draining in the provider.',
   'source_sha256':{f.name:hashlib.sha256(f.read_bytes()).hexdigest() for f in (a.backend,a.control)},
   'solver':subprocess.check_output([a.solver,'--version'],text=True).strip(),
   'results':results}
(a.out/'receipt.json').write_text(json.dumps(r,indent=2)+'\n')
print('VERIFIED_CPU15_ROB_HEAD_CONDITIONAL entries=16,32 excluded=2 satisfiable_controls=4')
