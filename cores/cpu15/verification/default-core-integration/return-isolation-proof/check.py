#!/usr/bin/env python3
"""Check the exact shared-reset return routing projection, not a full adapter proof."""
import hashlib,json,re,subprocess,sys
from pathlib import Path
root,z3,out=map(Path,sys.argv[1:])
out.mkdir(parents=True,exist_ok=True)
pol='cores/cpu15/rtl/policy_integrated/'
eng='cores/cpu15/rtl/runahead_integrated/cpu15_runahead_engine.sv'
core=pol+'cpu15_policy_core.sv'; adapter=pol+'cpu15_policy_adapter.sv'
def norm(s):return re.sub(r'\s+','',re.sub(r'//[^\n]*','',s))
def exact(name,*snippets):
    s=norm((root/name).read_text())
    for v in snippets:assert s.count(norm(v))==1,(name,v)
exact(core,
 'runahead_engine( .clk_i,.rst_ni(ra_controller_rst_q),.start_i',
 'runahead_memory( .policy_domain_i(policy_domain), .clk_i,.rst_ni(ra_controller_rst_q),.explore_enable_i',
 '.response_valid_i(ra_engine_response_valid),.response_ready_o(ra_engine_response_ready)',
 '.engine_response_valid_o(ra_engine_response_valid),.engine_response_ready_i(ra_engine_response_ready)')
exact(eng,'assign response_ready_o=rst_ni;')
exact(adapter,
 "response_index=int'(mem_response_i.id);response_matches=0;return_owner='0;",
 "if(response_index<TOTAL)begin response_matches=slots_q[response_index].valid&& (slots_q[response_index].sent||(physical_fire&&int'(hold_index_q)==response_index));",
 'if(response_matches)begin if(response_index==0)begin core_response_valid_o=mem_response_valid_i&&rst_ni;',
 'return_allow=core_response_ready_i; end else begin engine_response_valid_o=mem_response_valid_i&&rst_ni;',
 'return_allow=engine_response_ready_i; end mem_response_ready_o=rst_ni&&return_allow;',
 'response_o.killed=slots_q[response_index].killed||(cancel_explore_i&&response_index!=0);',
 'prefetch_fill_valid_o=response_o.valid&&response_index>=2&&!response_o.killed&&!mem_response_i.error;',
 'response_fire=mem_response_valid_i&&mem_response_ready_o&&response_matches;')
source='''(set-logic QF_BV)
(declare-const idx (_ BitVec 16))
(declare-const total (_ BitVec 16))
(declare-const local_up Bool)
(declare-const valid Bool)
(declare-const slot_valid Bool)
(declare-const slot_sent Bool)
(declare-const same_send Bool)
(declare-const core_ready Bool)
(declare-const cancelled Bool)
(declare-const killed Bool)
(declare-const err Bool)
(declare-const active Bool)
(define-fun slot0 () Bool (= idx #x0000))
(define-fun fetch () Bool (= idx #x0001))
(define-fun explore () Bool (bvuge idx #x0002))
(define-fun match_owner () Bool (and (bvult idx total) slot_valid (or slot_sent same_send)))
(define-fun core_valid () Bool (and valid local_up match_owner slot0))
(define-fun eng_valid () Bool (and valid local_up match_owner (not slot0)))
(define-fun engine_ready () Bool local_up)
(define-fun allowed () Bool (ite slot0 core_ready engine_ready))
(define-fun taken () Bool (and valid local_up match_owner allowed))
(define-fun was_killed () Bool (or killed (and cancelled (not slot0))))
(define-fun fill () Bool (and taken explore (not was_killed) (not err)))
(assert (or (= total #x0003) (= total #x0004) (= total #x0006)))
'''
checks={
 'matched-engine-return-never-backpressured-when-up':('(assert (and eng_valid (not taken)))','unsat'),
 'blocked-ordinary-return-cannot-pass':('(assert (and core_valid (not core_ready) taken))','unsat'),
 'ordinary-return-does-not-depend-on-exploration-control':('(assert (and core_valid core_ready (or active cancelled) (not taken)))','unsat'),
 'one-return-cannot-route-to-both-consumers':('(assert (and core_valid eng_valid))','unsat'),
 'killed-or-errored-return-cannot-fill':('(assert (and fill (or was_killed err)))','unsat'),
 'instruction-or-ordinary-return-cannot-fill':('(assert (and fill (or slot0 fetch)))','unsat'),
 'cancel-can-drain-without-fill':('(assert (and eng_valid explore cancelled (not active) taken (not fill)))','sat'),
 'ordinary-backpressure-is-real':('(assert (and core_valid (not core_ready) (not taken)))','sat'),
 'activity-gated-ready-mutation-blocks-draining':('(define-fun bad_eng_ready () Bool (and local_up active))\n(assert (and eng_valid cancelled (not active) (not bad_eng_ready)))','sat'),
}
results={}
for name,(statement,want) in checks.items():
    p=out/(name+'.smt2');p.write_text(source+statement+'\n(check-sat)\n')
    got=subprocess.check_output([str(z3),str(p)],text=True).strip()
    assert got==want,(name,got,want)
    results[name]=got
m={'candidate_commit':'6468285166334f80b05d4eead917baf05ac46f52',
   'scope':'Conditional source-bound return-routing projection for matched owners in the shared live reset epoch. No engine-ready stall, ownership class isolation, and no canceled/error fill. Does not prove provider fairness, ordinary service readiness or global progress.',
   'source_sha256':{p:hashlib.sha256((root/p).read_bytes()).hexdigest() for p in (adapter,core,eng)},
   'solver':subprocess.check_output([str(z3),'-version'],text=True).strip(),'results':results}
(out/'receipt.json').write_text(json.dumps(m,indent=2)+'\n')
print(json.dumps(results))
