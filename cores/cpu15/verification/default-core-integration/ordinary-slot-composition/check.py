"""Compose service lifetime with the reserved ordinary adapter slot."""
from pathlib import Path
from hashlib import sha256
import json,re,subprocess,sys
root,z3,dst=map(Path,sys.argv[1:]);dst.mkdir(exist_ok=True,parents=True)
pfx='cores/cpu15/rtl/policy_integrated/'
core=pfx+'cpu15_policy_core.sv';svc=pfx+'cpu15_policy_service.sv'
ad=pfx+'cpu15_policy_adapter.sv';cr='cores/cpu15/rtl/runahead/cpu15_runahead_credits.sv'
def norm(x):return re.sub(r'\s+','',re.sub(r'//[^\n]*','',x))
def pin(p,*terms):
 s=norm((root/p).read_text())
 for t in terms:assert s.count(norm(t))==1,(p,t)
pin(core,
 '.req_valid_o(core_req_valid),.req_ready_i(core_req_ready),.req_o(core_req),',
 '.rsp_valid_i(core_rsp_valid),.rsp_ready_o(core_rsp_ready),.rsp_i(core_rsp),',
 '.core_valid_i(core_req_valid),.core_ready_o(core_req_ready),.core_request_i(core_req),',
 '.core_response_valid_o(core_rsp_valid),.core_response_ready_i(core_rsp_ready),.core_response_o(core_rsp),')
pin(svc,
 'data_request_q<=\'0;request_q<=\'0;next_id_q<=0;active_id_q<=0;outstanding_q<=0;',
 'if(req_valid_o&&req_ready_i)begin active_id_q<=next_id_q;next_id_q<=next_id_q+1\'b1;outstanding_q<=1;end',
 'if(rsp_valid_i&&rsp_ready_o)begin assert(outstanding_q&&rsp_i.id==active_id_q)else $fatal(1,"CPU11_SERVICE_RESPONSE_OWNER");outstanding_q<=0;end',
 'rsp_ready_o=(mmu_response_ready&&!mmu_flush)||bus_state_q==BUS_WAIT;',
 'BUS_SEND:if(req_ready_i)bus_state_q<=BUS_WAIT;',
 '.mem_valid_i(rsp_valid_i&&!mmu_flush),.mem_ready_o(mmu_response_ready),')
assert len(re.findall(r'\boutstanding_q\s*<=',(root/svc).read_text()))==3
pin(ad,
 "core_owner.parent.domain=16'hffff;",
 "assert(engine_context_i[23:8]==policy_domain_i&&policy_domain_i[15:14]==2'b00&&engine_sequence_i!=0)",
 ".cancel_explore_i,.cancel_all_i(1'b0),",
 '.trigger_valid_i(core_valid_i),.demand_valid_i(engine_eligible&&engine_instruction_i),',
 'core_ready_o=trigger_ready;','trigger_free==!slots_q[0].valid&&demand_free==!slots_q[1].valid)',
 'if(response_index==0)begin core_response_valid_o=mem_response_valid_i&&rst_ni; core_response_o.id=slots_q[0].request.id; return_allow=core_response_ready_i; end',
 'admit_index=credit_class==0?0:(credit_class==1?1:free_explore);',
 'response_fire=mem_response_valid_i&&mem_response_ready_o&&response_matches;',
 'if(response_fire)begin slots_q[response_index].valid<=0;slots_q[response_index].sent<=0;slots_q[response_index].killed<=0;end')
pin(cr,
 'eligible_trigger=rst_n && !cancel_all_i && trigger_valid_i && !valid_q[0] && !duplicate_trigger;',
 'if (eligible_trigger && eligible_demand) chosen=prefer_demand_q?1:0;',
 'else if (eligible_trigger) chosen=0;',
 'trigger_ready_o=chosen==0;',
 'if (chosen<2) prefer_demand_q<=chosen==0;',
 'if (owner_q[i]==trigger_owner_i) duplicate_trigger=1;')
m='''(set-logic QF_BV)
(declare-const up Bool)
(declare-const offered Bool)
(declare-const slot Bool)
(declare-const svc-owned Bool)
(declare-const fetch-eligible Bool)
(declare-const prefer-fetch Bool)
(declare-const matching-terminal Bool)
(declare-const receiver-ready Bool)
(declare-const fetch-eligible-next Bool)
(declare-const normal-bus-wait Bool)
(declare-const ptw-wait Bool)
(declare-const mmu-flush Bool)
(declare-const engine-owner-live Bool)
(declare-const engine-domain (_ BitVec 16))
(define-fun second-alias () Bool
 (and engine-owner-live (= engine-domain #xffff)))
(define-fun enabled () Bool (and up offered (not slot) (not second-alias)))
(define-fun take () Bool (and enabled (not (and fetch-eligible prefer-fetch))))
(define-fun take-fetch () Bool (and up fetch-eligible (or (not enabled) prefer-fetch)))
(define-fun receive () Bool (or normal-bus-wait (and ptw-wait (not mmu-flush))))
(define-fun terminal () Bool (and up slot matching-terminal receiver-ready))
(define-fun slot-next () Bool (and up (not terminal) (or slot take)))
(define-fun svc-next () Bool (and up (not terminal) (or svc-owned take)))
(define-fun prefer-fetch-next () Bool (ite take true (ite take-fetch false prefer-fetch)))
(define-fun take-next-live () Bool
 (and up offered (not slot-next) (not second-alias)
      (not (and fetch-eligible-next prefer-fetch-next))))
'''
invariant='''(assert (= slot svc-owned))
(assert (=> engine-owner-live (= ((_ extract 15 14) engine-domain) #b00)))
'''
qs={
 'operating-coupling-preserved':(invariant+'(assert (not (= slot-next svc-next)))','unsat'),
 'ordinary-pending-identity-blocks-second-admission':('(assert (and slot take))','unsat'),
 'ordinary-send-and-terminal-do-not-coadmit':('(assert (and take terminal))','unsat'),
 'isolated-class-domains-prevent-ordinary-duplicate':(invariant+'(assert second-alias)','unsat'),
 'persistent-ordinary-first-or-second-eligible-edge':(invariant+'(assert (and up offered (not svc-owned) (not take) (not take-next-live)))','unsat'),
 'matching-response-can-consume-in-known-wait-states':('(assert (and (or normal-bus-wait (and ptw-wait (not mmu-flush))) (not receive)))','unsat'),
 'competing-fetch-can-win-first-not-second':(invariant+'(assert (and up offered (not slot) fetch-eligible prefer-fetch (not take) take-next-live))','sat'),
 'response-backpressure-retains-owner':(invariant+'(assert (and up slot matching-terminal (not receiver-ready) slot-next svc-next))','sat'),
 'epoch-flush-may-block-walk-response':('(assert (and ptw-wait mmu-flush (not normal-bus-wait) (not receive)))','sat'),
 'unrestricted-engine-domain-can-falsely-match':('(assert (and up offered (not slot) second-alias (not take)))','sat')
}
out={}
for n,(q,want) in qs.items():
 path=dst/(n+'.smt2');path.write_text(m+q+'\n(check-sat)\n')
 got=subprocess.check_output([str(z3),str(path)],text=True).strip();assert got==want,(n,got,want)
 out[n]=got
receipt={'candidate':'6468285166334f80b05d4eead917baf05ac46f52',
 'scope':'Inductive operating-interval projection of ordinary slot occupancy and service owner admission. Match terminal mapping, joint initial empty state, legitimate engine domain, and stable operation are premises. Does not prove arbitrary provider fairness, resets, flushes, or serial admission.',
 'source_sha256':{p:sha256((root/p).read_bytes()).hexdigest() for p in (core,svc,ad,cr)},
 'solver':subprocess.check_output([str(z3),'-version'],text=True).strip(),'results':out}
(dst/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
print(out)
