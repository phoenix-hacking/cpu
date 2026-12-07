#!/usr/bin/env python3
"""Materialize finite legal qualification domains, never simulation outcomes.

All witnesses must come from the independently checked SystemVerilog drivers.
This script enumerates only the declared input products and causal exclusions;
it does not read run logs or infer that any requirement has passed.
"""
from itertools import product
from pathlib import Path
import json

HERE = Path(__file__).resolve().parent
REQS = {r['id']: r for r in json.loads((HERE/'requirements.json').read_text())['requirements']}
requirements = {}

def values(n, start=0):
    return [str(v) for v in range(start, n)]

def add(number, name, tier, axes, description, exclude=None, source=None):
    rid = f'CPU11-V{number:03d}'
    cells, exclusions = [], []
    for combination in product(*axes.values()):
        point = dict(zip(axes, combination))
        cell = ','.join(f'{a}={v}' for a,v in point.items())
        reason = exclude(point) if exclude else None
        if reason:
            exclusions.append({'cell': cell, 'reason': reason})
        else:
            cells.append(cell)
    group = {'name': name, 'runs': [f'{tier}-seed-1', f'{tier}-seed-42'],
             'axes': axes, 'cells': cells, 'exclusions': exclusions,
             'description': description,
             'witness_source': source or f'cores/cpu11/tb/cpu11_{tier.replace("-", "_")}_tb.sv'}
    requirements.setdefault(rid, {'interaction': REQS[rid]['original_coverage'], 'groups': []})['groups'].append(group)
    return group

memory='cores/cpu11/tb/cpu11_memory_matrix_tb.sv'
add(1,'policy-cache','memory-matrix',
    {'policy':values(3),'unresolved':['1','2'],'cache':values(2),'relation':values(3)},
    'All three actual LSQ policies, one/two unresolved older stores, actual cold/hot outcomes in the instantiated nonblocking cache, and exact byte alias / same-page disjoint word / same-offset different physical page. Aliasing stores write one byte each so conservative forwarding still requires a genuine cache access. Speculative alias readers must replay and return the independently merged corrected word.', source=memory)
add(2,'late-store-chain','backend-matrix',
    {'latency':values(3),'depth':values(4),'state':values(3),'boundary':values(2)},
    'Actual LSQ plus backend. Hold the older store translation until 0/3/9 extra cycles after the reader is offered, accepted/outstanding, or fully completed; create zero to three dependent ALUs, with retirement held/ready on detection. The independent byte/age/version oracle requires exact inclusive recovery, preserves the older store, rejects all stale architectural effects, and checks corrected reexecution.')
geometries=[f's{s}l{l}a{a}b{b}' for s in range(4) for l in range(7) for a in range(8) if a%(1<<s)==0 for b in range(8) if b%(1<<(l%4))==0]
g=add(3,'byte-age','memory-matrix',
    {'geometry':geometries,'age':values(3),'mode':values(2)},
    'The geometry axis is the exhaustive 435-element legal relational domain of all four store widths, all seven signed/unsigned load encodings, and every naturally aligned store/load byte offset within an eight-byte word. Each geometry uniquely fixes the exact overlap mask, including disjoint/partial/full overlap. Cross every geometry with one older producer / youngest of two older producers / excluded younger producer, and ready-data merge / unavailable-data stall. Byte-address enumeration checks each selected dynamic producer and final extended value.',source=memory)
g['geometry_encoding']={'pattern':'s<store-size-log2>l<load-funct3>a<store-byte-offset>b<load-byte-offset>',
 'store_width_bytes':[1,2,4,8], 'load_funct3':[0,1,2,3,4,5,6],
 'load_width_bytes':[1,2,4,8,1,2,4],
 'alignment_rule':'offset modulo width is zero; both accesses fit entirely in one aligned eight-byte word',
 'overlap_rule':'intersection of [store_offset,store_offset+store_width) and [load_offset,load_offset+load_width)',
 'legal_geometries':435}
add(4,'split-ready','memory-matrix',
    {'order':values(3),'alias':values(2),'latency':values(3),'policy':values(3)},
    'Address first, data first, and same-cycle source release; real alias/disjoint words; source release after 14/19/24 cycles; all policies. Exact independently observed issue inhibition, eventual completion, and speculative replay are required.',source=memory)
add(5,'translation','memory-matrix',
    {'alias':values(3),'timing':values(3),'permission':values(4)},
    'Different VA/same PA, same page offset/different PA, and identical VA/PA; translation responses delayed 0/3/6 cycles; permitted, store denied, load denied, or both denied. Faulted readers never enter late-store/snoop replay and physical aliases replay only after successful translation.',source=memory)
def ssit_exclude(p):
    tags,live,relation,wait,violation=map(int,p.values())
    predicted=tags==1 and live==1
    required_wait=(1 if relation else 2) if predicted else 0
    required_violation=int(live==1 and relation==1 and not predicted)
    if wait!=required_wait or violation!=required_violation:
        return 'In this exact training/live-producer/address setup the observed wait class and late physical violation are causally determined; inventing another outcome would contradict the independently specified experiment.'
add(6,'store-set','memory-matrix',
    {'tags':values(4),'lfst':values(2),'dependence':values(2),'wait':values(3),'violation':values(2)},
    'Tags are absent, trained exact hit, direct-map collision replacement, or allocation-aged. LFST has no live producer or an unresolved exact dynamic producer. Candidate address is false/true dependence; observed wait is none/true/false and violation absent/present. Train and age through actual LSQ allocations and exact violation events, then check waiting, release and exact replay independently.',exclude=ssit_exclude,source=memory)
add(7,'producer-lifetime','memory-matrix',
    {'removal':values(2),'wrap':values(2),'generation':values(2),'waiters':['1','2','3']},
    'Kill or head-complete/remove the predicted producer; no ROB-slot traversal or a complete ENTRIES+1 slot traversal; first or retrained predictor dynamic generation; one/two/three waiting loads. Immediately reuse the removed slot for a fresh unrelated token. Every old waiter must release and must never attach to the replacement. Slot wrap is tested; monotonic 64-bit token overflow is prohibited by the architectural contract.',source=memory)
add(8,'waiter-refill','cache-matrix',
    {'waiters':['1','2','3'],'killed':values(8),'refill':values(3),'pressure':['1','2']},
    'Every killed subset of one/two/three actual merged consumers, killed while the lower offer is held, after acceptance with an outstanding response, or on the refill edge. Cross one/two real allocated MSHRs. Independent accepted-owner, exact survivor, byte-value and transport ledgers require one physical read per MSHR and no completion for a killed consumer.',
    exclude=lambda p:'Killed subset addresses a nonexistent waiter; subsets are exactly the powerset of the declared waiter count.' if int(p['killed'])>=1<<int(p['waiters']) else None)
add(9,'coherent-contention','coherence-matrix',
    {'events':values(4),'state':values(3),'channel':values(5),'arbitration':values(2)},
    'Actual inherited two-hart MSI fabric, L1s and L2 with independent serialization, authoritative-byte, reservation and single-writer oracles. Events: eviction/refill plus peer read; eviction/refill plus peer store; local store plus peer read; eviction/refill/local store plus peer store. Initial private line I/S/M, with dirty authoritative data initially in L2 or M owner. Block no channel, private response, external dirty-writeback offer, external return, or core response. Prime and verify both real round-robin first-grant orders. Every blocked cell must observe the named held channel, then drain both harts through quiescence.',
    exclude=lambda p:'A warm local-store/peer-read hit interaction performs no external refill or writeback, so an external lower request/response cannot be blocked in that cell.' if p['events']=='2' and p['channel'] in ('2','3') else None)
add(10,'reader-order','memory-matrix',
    {'order':values(2),'values':values(2),'probe':values(3),'fence':values(3)},
    'Two same-line readers with both actual issue orders, equal/distinct observed words, and probe before issue / while both requests are outstanding / after both complete. Cross no barrier, FENCE, and SFENCE-class serial barrier. The oracle observes actual first issue; pre-observation probes do not replay, and post-observation probes always choose the oldest dynamic reader regardless of execution order.',source=memory)
add(11,'serial-effects','memory-matrix',
    {'operation':values(5),'occupancy':['2','5','8'],'speculation':values(2),'invalidation':values(2)},
    'LSQ-side boundary cross: ordinary store, noncacheable load, and ordinary load behind FENCE / AMO / CSR barriers; two/five/eight occupied live slots; authorised oldest access or speculative younger access; absent/present unrelated coherence probe. Exact requests, byte results and one-store authorization are checked. Actual serial execution/reservation semantics are covered by the mandatory serial-coherent group.',source=memory)
add(11,'serial-coherent','serial-matrix',
    {'operation':values(6),'occupancy':['2','4','8'],'speculation':values(2),'invalidation':values(2)},
    'Actual backend, LSQ, privilege service and two-hart MSI fabric: FENCE, AMOADD.D, LR/SC pair, MMIO load, MMIO store and ordinary store; two/four/eight live queue entries, with every slot besides the target and optional older producer filled by actual ordinary loads and exact LSQ occupancy checked; head-held or blocked behind an older pending execution; absent/present real peer write invalidating a primed private line. Independent register lifetime, youngest-older values, head authorization, authoritative bytes, device effect and exact reservation outcome are all required.')
add(12,'recovery-priority','backend-matrix',
    {'causes':values(5),'ages':values(2),'completion':values(2),'retirement':values(2)},
    'Replay; branch; replay+branch; head fault+branch; or replay+head fault+branch. Permute branch/reader age, return the reader on the event edge or complete it before the event, and hold/enable retirement. Independent dynamic-age, precise-fault, result arbitration and ownership reconstruction checks decide the recovery boundary and forbid a detected reader from retiring.')
def reset_exclude(p):
    state,occupancy,replay,policy,late=map(int,p.values())
    outstanding=occupancy!=0 or state in (1,2)
    if replay and not occupancy:return 'An outstanding-reader replay requires at least one physically observed miss; zero-MSHR state has no reader to replay.'
    if policy==0 and late:return 'Joint cold reset cancels DUT and physical provider together, so a pre-reset late response is forbidden by this reset contract.'
    if policy==1 and ((outstanding and not late) or (not outstanding and late)):
        return 'Full flush drains held/accepted transport obligations; a late response exists exactly when a store offer or MSHR was outstanding at the recovery boundary.'
add(14,'reset-obligations','reset-matrix',
    {'store':values(4),'mshrs':values(3),'replay':values(2),'policy':values(2),'late':values(3)},
    'Store state is speculative/nonhead, authorised cache-owned lower offer, physically accepted write awaiting response, or completed write. Cross zero/one/two actual MSHRs; no replay/real snoop replay; joint DUT/provider cold reset or full speculative flush; no old response, immediate post-flush response, or delayed post-flush response. Accepted physical bytes persist; full flush drains authorised stores exactly once; speculative and cancelled offers never write; a new dynamic reader checks retained bytes.',exclude=reset_exclude)

add(14,'warm-quiesce','warm-reset-matrix',
    {'lines':['1','2','4'],'hold':values(2),'latency':values(2)},
    'Actual two-hart CPU11 SMP wrapper. First boot commits one/two/four independently checked resident dirty data lines and halts. Complete coherent quiescence before asserting per-hart reset for three/seven clock cycles (one/five hold steps plus two quiesce-release clocks), with immediate/variable backing responses. Restart the reset hart and a cold-held peer; both independent ISA and dynamic-owner models must read every retained committed byte. The negative bypasses quiescence and must hit the actual wrapper protocol assertion.')

add(5,'permission','service-matrix',
    {'page':values(6),'request':values(2),'translation':values(2),'eventual':values(2)},
    'Actual CPU11 privilege service and MMU. Page conditions are executable, execute-denied, unmapped, physical-error, PMP execute-denied, and only the first halfword executable. Cross demand/prefetch, bare/Sv39, and eventual demand/discard. Independent table/physical address model checks exact fault/drop/bytes, no prefetch page walk, no speculative trap CSR effect, and a precise eventual halfword fault.')
add(14,'service_context','service-matrix',
    {'fence':values(3),'representation':['walker'],'phase':values(3),'contextchange':values(2),'latency':values(3)},
    'Actual FENCE.I, SFENCE.VMA and SATP write execute and retire while an old-root page-table response is returned before/on/after invalidation. Cross unchanged/changed code or mapping and response delays zero/one/two. Require the exact simultaneous-response ready suppression, fresh three-level walk under retained/new root, independently selected code bytes/PA, and demand-established prefetch permission in the new context.')

out={'schema_version':1,'cpu':11,'requirements':requirements}
(HERE/'matrix-domains.json').write_text(json.dumps(out,indent=2)+'\n')
print('CPU11 matrix groups:',sum(len(r['groups']) for r in requirements.values()))
print('CPU11 required cells:',sum(len(g['cells']) for r in requirements.values() for g in r['groups']))
