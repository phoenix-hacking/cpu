"""Source-pinned poison recurrence and explorer branch/address qualification."""
from pathlib import Path
from hashlib import sha256
import json,re,subprocess,sys
root,z3,out=map(Path,sys.argv[1:]);out.mkdir(exist_ok=True,parents=True)
p='cores/cpu15/rtl/runahead_integrated/'
reg=p+'cpu15_runahead_operand_map.sv';eng=p+'cpu15_runahead_engine.sv'
def norm(s):return re.sub(r'\s+','',re.sub(r'//[^\n]*','',s))
def one(p,*items):
 s=norm((root/p).read_text())
 for x in items:assert s.count(norm(x))==1,(p,x)
one(reg,
 'source0_bad=source0_used_i && (!valid_q[source0_index_i] || owner_q[source0_index_i]!=source0_owner_i || poison_q[source0_index_i] || (alloc_valid_i && alloc_index_i==source0_index_i));',
 'source1_bad=source1_used_i && (!valid_q[source1_index_i] || owner_q[source1_index_i]!=source1_owner_i || poison_q[source1_index_i] || (alloc_valid_i && alloc_index_i==source1_index_i));',
 'destination_matches=!destination_write_i || (valid_q[destination_index_i] && owner_q[destination_index_i]==destination_owner_i && !(alloc_valid_i && alloc_index_i==destination_index_i));',
 'execute_ready_o=rst_n && active_i && !clear_i;',
 'execute_accepted_o=execute_valid_i && execute_ready_o && destination_matches;',
 'result_poison_o=force_poison_i || source0_bad || source1_bad;',
 "result_value_o=result_poison_o?'0:calculated;",
 "address_request_o=execute_accepted_o && operation_i==2'd3 && !result_poison_o;",
 "branch_valid_o=execute_accepted_o && operation_i==2'd2 && !result_poison_o;",
 'branch_taken_o=branch_valid_o && a==b;',
 'poison_q[destination_index_i]<=result_poison_o;',
 'valid_q[alloc_index_i]<=1; owner_q[alloc_index_i]<=alloc_owner_i;',
 'value_q[alloc_index_i]<=alloc_value_i; poison_q[alloc_index_i]<=alloc_poison_i;')
one(eng,
 '.result_value_o(map_result),.result_poison_o(map_poison),',
 "pseudo_o.kind=RA_BRANCH;pseudo_o.branch_suppressed=map_poison;",
 'pseudo_o.branch_taken=!map_poison&&(decoded==D_BEQ?map_taken:!map_taken);',
 "if(pseudo_o.branch_taken)next_pc=pc_q+immediate;",
 'address_q<=map_result;address_poison_q<=map_poison;address_source_q<=map_source0_value;',
 '(state_q==PREFETCH&&address_allowed&&!address_poison_q)',
 'local_load_result=address_poison_q||!address_allowed||temporary_invalid||temporary_complete||')
m='''(set-logic QF_UF)
(declare-const awake Bool)
(declare-const execute Bool)
(declare-const use0 Bool)
(declare-const use1 Bool)
(declare-const valid0 Bool)
(declare-const valid1 Bool)
(declare-const owner0 Bool)
(declare-const owner1 Bool)
(declare-const poison0 Bool)
(declare-const poison1 Bool)
(declare-const realloc0 Bool)
(declare-const realloc1 Bool)
(declare-const force-poison Bool)
(declare-const dst-write Bool)
(declare-const dst-valid Bool)
(declare-const dst-owner Bool)
(declare-const dst-realloc Bool)
(declare-const old-dst-poison Bool)
(declare-const allocator-poison Bool)
(declare-const condition Bool)
(declare-const branch-kind Bool)
(declare-const addr-kind Bool)
(declare-const captured-address-poison Bool)
(declare-const prefetch-state Bool)
(declare-const address-allowed Bool)
(define-fun bad0 () Bool (and use0 (or (not valid0) (not owner0) poison0 realloc0)))
(define-fun bad1 () Bool (and use1 (or (not valid1) (not owner1) poison1 realloc1)))
(define-fun accepted () Bool (and awake execute (or (not dst-write) (and dst-valid dst-owner (not dst-realloc)))))
(define-fun poisoned () Bool (or force-poison bad0 bad1))
(define-fun dst-poison-next () Bool
  (and awake (ite dst-realloc allocator-poison (ite (and accepted dst-write) poisoned old-dst-poison))))
(define-fun address-valid () Bool (and accepted addr-kind (not poisoned)))
(define-fun branch-valid () Bool (and accepted branch-kind (not poisoned)))
(define-fun explorer-takes-branch () Bool (and awake execute branch-kind (not poisoned) condition))
(define-fun explorer-prefetch-offer () Bool (and awake prefetch-state address-allowed (not captured-address-poison)))
'''
tests={
 'every-used-unavailable-operand-poisons':('(assert (or bad0 bad1))\n(assert (not poisoned))','unsat'),
 'one-step-chain-preserves-poison-on-owned-destination':('(assert (and accepted dst-write poisoned (not dst-poison-next)))','unsat'),
 'same-cycle-destination-allocator-cannot-be-overwritten':('(assert (and accepted dst-write dst-realloc))','unsat'),
 'stale-owner-or-source-collision-cannot-be-read-as-valid':('(assert (and use0 (or (not owner0) realloc0) (not bad0)))','unsat'),
 'poison-prevents-branch-and-address-side-effects':('(assert (and poisoned (or explorer-takes-branch branch-valid address-valid)))','unsat'),
 'captured-poisoned-address-cannot-offer-prefetch':('(assert (and captured-address-poison explorer-prefetch-offer))','unsat'),
 'unused-invalid-operand-does-not-poison-independent-instruction':('(assert (and (not use0) (not valid0) (not use1) (not force-poison) (not poisoned)))','sat'),
 'legitimate-reallocation-may-replace-prior-poison':('(assert (and awake old-dst-poison dst-realloc (not allocator-poison) (not dst-poison-next)))','sat'),
 'dropped-second-poison-edge-control':('(assert (and (not force-poison) (not bad0) bad1 poisoned))','sat'),
 'removed-engine-branch-gate-control':('(assert (and awake execute branch-kind poisoned condition (not explorer-takes-branch)))','sat'),
}
r={}
for name,(q,want) in tests.items():
 f=out/(name+'.smt2');f.write_text(m+q+'\n(check-sat)\n')
 got=subprocess.check_output([str(z3),str(f)],text=True).strip();assert got==want,(name,got,want)
 r[name]=got
receipt={'candidate':'6468285166334f80b05d4eead917baf05ac46f52',
 'scope':'Exact-source projection of operand poison recurrence, accepted owned destination, actual engine branch gate and captured-address prefetch gate. An arbitrarily long otherwise-uninterrupted dependent chain follows by repeated application. Fresh independent producer and allocation intentionally change history. This is not whole-core formal equivalence or every traffic/recovery combination.',
 'source_sha256':{p:sha256((root/p).read_bytes()).hexdigest() for p in (reg,eng)},
 'solver':subprocess.check_output([str(z3),'-version'],text=True).strip(),'results':r}
(out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
print(r)
