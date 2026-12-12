from pathlib import Path
import argparse,hashlib,json,itertools
ap=argparse.ArgumentParser()
ap.add_argument('--adapter',type=Path,required=True)
ap.add_argument('--out',type=Path,required=True)
a=ap.parse_args()
s=' '.join(a.adapter.read_text().split())
for anchor in [
    'selection=prefer_fetch_q?1:0;',
    'else if(slots_q[0].valid&&!slots_q[0].sent)selection=0;',
    'if(!hold_valid_q&&selection>=0)begin',
    "prefer_fetch_q<=selection==0;",
    'physical_fire=mem_valid_o&&mem_ready_i;',
    'slots_q[hold_index_q].sent<=1;hold_valid_q<=0;',
    'if(response_index==0)begin',
    'return_allow=core_response_ready_i;',
    'mem_response_ready_o=rst_ni&&return_allow;',
    'if(response_fire)begin slots_q[response_index].valid<=0;',
    'core_ready_o=trigger_ready;',
]:
    assert anchor in s,anchor
# State is (current offered request type, preference bit, duration of ready
# drought for the current holder). An admitted ordinary request remains live
# and unsent throughout each path until the terminal handshake. We admit all
# combinations of other traffic and over-approximate both fetch and prefetch
# population changes every cycle. The old holder is deliberately unconstrained.
def compute(R,broken=False):
    states={(h,f,0) for h,f in itertools.product(('idle','ordinary','fetch','prefetch'),(False,True))}
    history=[]
    cover=set()
    for t in range(1,3*R+4):
        todo=set()
        for hold,pref,drought in states:
            if hold=='idle':
                for fetch in (False,True):
                    select='fetch' if fetch and (pref or broken) else 'ordinary'
                    todo.add((select,(select=='ordinary') if not broken else pref,0))
            else:
                if hold=='ordinary':cover.add(t)
                else:todo.add(('idle',pref,0))
                if drought+1<R:todo.add((hold,pref,drought+1))
        states=todo
        history.append(len(states))
        if not states:break
    return max(cover),bool(states),history
rows=[]
for R in (1,2,3,4,8,16,64):
    finish,pending,trace=compute(R)
    assert finish==3*R+2 and not pending,(R,finish,pending)
    # Under the deliberate bad selector, continuous eligible fetch can win
    # even when the preference bit should transfer ownership to ordinary.
    _,negative,_=compute(R,True)
    assert negative
    for D,C in ((1,1),(5,3),(24,8)):
        # D is from physical acceptance until first stable head offer to slot
        # zero; it includes provider return-queue/HOL delay. C bounds the wait
        # to consume that offer. Extra boundary cycle covers slot clear and
        # availability for re-admission at the next ordinary offer.
        H=3*R+2
        rows.append(dict(R=R,D=D,C=C,ordinary_send_cycles=H,
                         ordinary_drain_cycles=H+D+C,
                         queued_ordinary_readmit_cycles=H+D+C+1,
                         frontier_sizes=trace,fetch_priority_negative_unfinished=negative))
a.out.mkdir(parents=True,exist_ok=True)
r={'source_sha256':hashlib.sha256(a.adapter.read_bytes()).hexdigest(),
   'scope':'Exhaustive finite holder and two-critical-class arbitration projection of the actual policy adapter source; not full RTL equivalence or fairness of the fabric.',
   'inputs':'Continuous ordinary owner, no joint reset, accepted other owners may be held. Every valid physical holder sees ready within R. Every accepted ordinary request is offered as the matching stable head response within D, then its consumer ready within C.',
   'cannot_claim':'External fairness or head-of-line block is not proved. The ordinary slot is single. This does not bound arrival or in-core availability before admission, aborted externally reset ownership, or arbitrary sustained architectural progress.',
   'results':rows}
(a.out/'receipt.json').write_text(json.dumps(r,indent=2)+'\n')
print('CPU15_POLICY_ADAPTER_BOUND_PASS rate_cases=7 provider_envelopes=21 send=3R+2')
