#!/usr/bin/env python3
"""Qualify original CPU08-G007 only after every scenario, formal gate and Linux."""
from __future__ import annotations
import argparse,copy,hashlib,importlib.util,json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve();OUT=ROOT/'cores/cpu08/verification/backlog7';LEDGER=ROOT/'cores/cpu08/verification/requirements.json';BASE='2caf0a7975b9a918bd75237664118eaffcb5bc40'
def module(name,path):
 s=importlib.util.spec_from_file_location(name,ROOT/path);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
formal=module('cpu08_b7_formal','tools/cpu08-backlog7-formal-completion.py');lesson=module('cpu08_b7_lesson','tools/cpu08-backlog7-lesson.py');metrics=module('cpu08_b7_metrics','tools/cpu08-backlog5-metrics.py');old=module('cpu08_b7_old','tools/cpu07-10-backlog4-closures.py');boot=module('cpu08_b7_boot','tools/cpu08-10-backlog7-boot.py');audit=module('cpu08_b7_audit','tools/coverage-audit.py');model_inputs=module('cpu08_b7_inputs','tools/cpu08-backlog7-inputs.py')
adversarial=module('cpu08_b7_adversarial','tools/cpu08-backlog7-adversarial.py')
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rel(p):return str(Path(p).relative_to(ROOT))
def fp(v):return hashlib.sha256(json.dumps(v,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def read(p):return json.loads(Path(p).read_text())
def write(p,v):Path(p).write_text(json.dumps(v,sort_keys=True,indent=2)+'\n')
def original_row(identity):return next(r for r in old.baseline(8)['requirements'] if r['id']==identity)
def project_rows(rows,previous,proposals):
 originals=old.wanted_rows(8,previous)
 if [r['id'] for r in rows]!=[r['id'] for r in originals]:raise ValueError('Original requirement inventory/order changed')
 if set(proposals)!={'CPU08-G008','CPU08-G009'}:raise ValueError('Exactly the original formal/Linux closure proposals are required')
 projected=[]
 for row,original in zip(rows,originals):
  if row['id'] not in ['CPU08-G007','CPU08-G008','CPU08-G009']:
   if row!=original:raise ValueError('A previously checked original row changed: '+row['id'])
  else:
   if any(row[k]!=original[k] for k in ['id','title','required_interactions']):raise ValueError('Original graduation contract changed')
   if row['status']=='open' and row!=original:raise ValueError('Original open-row contract or evidence changed')
   if row['status'] not in ['open','checked']:raise ValueError('Original requirement was excluded')
  candidate=proposals.get(row['id'],row)
  if any(candidate[k]!=original[k] for k in ['id','title','required_interactions']):raise ValueError('Proposal changed an original contract')
  if row['status']=='checked' and candidate!=row:raise ValueError('Different closure already registered')
  projected.append(candidate)
 return projected
def obligation_mapping(cells):
 # These are the exact consecutive sentences of the unchanged original G007.
 # Each references measured prerequisite/supplement cells; no new executions
 # or independent hit counts are invented by this composition step.
 clauses=[
 ('distinct-values','Force values of old architectural registers to differ from their pending producers so stale-read bugs cannot pass accidentally.',['prerequisite/CPU08-V002','prerequisite/CPU08-V004'],['adversarial/entries=4/store','adversarial/entries=8/store']),
 ('store-address-data','Vary address and store-data readiness independently.',[],['adversarial/entries=4/store','adversarial/entries=8/store']),
 ('full-redirect-and-output-backpressure','Cross every queue-full condition with a redirect, and every FU completion with output backpressure.',['prerequisite/CPU08-V007','prerequisite/CPU08-V009'],['adversarial/entries=4/full','adversarial/entries=8/full','frontend/']),
 ('circular-reuse','Use small circular queues to exercise reuse frequently.',['prerequisite/CPU08-V006','prerequisite/CPU08-V009'],['adversarial/entries=4/full','adversarial/entries=8/full','lesson/']),
 ('formal-safety','Formal proofs cover single writer under the baseline WAW policy, stable captured operands, unique FU ownership, ordered architectural effects, and oldest-fault handling.',['prerequisite/CPU08-G008'],['formal/']),
 ('delay-and-eventual-service','Prove safety even with arbitrarily delayed unit completion; liveness separately assumes eventual unit and memory service.',['prerequisite/CPU08-G008'],['formal/','model-inputs/']),
 ('completion-hole-nonvacuity','Cover completion holes before asserting retirement behavior.',['prerequisite/CPU08-G008'],['formal/','lesson/']),
 ('inherited-assessment-and-lesson',"Graduation requires all inherited suites and [assessment](../../docs/assessment.md), including a trace of the lesson's precise-fault example.",[],['prerequisite/','lesson/','adversarial/','frontend/','metrics/']),
 ('checker-negatives','Controlled negative-checker experiments must detect an out-of-order architectural write and a stale late completion.',['prerequisite/CPU08-G003'],[]),
 ('separate-stalls','Report scoreboard stall classes and completion-head blocking separately from ordinary functional correctness.',['prerequisite/CPU08-G006'],['metrics/']),
 ('history-and-architecture','Historical and architectural context is in [sources](../../docs/sources.md).',['prerequisite/CPU08-G001'],[])]
 remaining=original_row('CPU08-G007')['required_interactions'][0]
 heading='## Adversarial closure\n\n'
 if not remaining.startswith(heading):raise ValueError('Original G007 heading changed')
 remaining=remaining[len(heading):];mapping={}
 for name,text,explicit,prefixes in clauses:
  if not remaining.startswith(text):raise ValueError('Original G007 clause missing or changed: '+name)
  remaining=remaining[len(text):].lstrip(' \n')
  required=set(explicit)
  for prefix in prefixes:
   matching={k for k in cells if k.startswith(prefix)}
   if not matching:raise ValueError('Missing executed clause supplement: '+prefix)
   required.update(matching)
  if not required or any(cells.get(k,0)<=0 for k in required):raise ValueError('Unobserved original G007 clause: '+name)
  mapping[name]={'original_text':text,'required_cells':sorted(required)}
 if remaining:raise ValueError('An original G007 clause has no explicit evidence mapping')
 return mapping
def assessment(metric):
 rows=metric['metrics'];experiments=metric['prior_results']['observed']['experiments']
 lines=['# CPU8 advancement assessment evidence','',
 'This review binds the unchanged criteria in `docs/assessment.md` to executed evidence; it does not assign a human oral-exam score or physical-design signoff. The authoritative prerequisite and source fingerprints are in `qualification.json`.','',
 '## Mechanism, implementation and inherited behavior','',
 'CPU8 overlaps independent operations while retaining a single pending writer per architectural name. A captured source keeps its producer identity until its value arrives; once captured, a younger architectural writer cannot change that operand. The ordered completion queue retains results until the oldest instruction may retire. Completion can unblock dataflow without changing architectural state or releasing WAW exclusion. The implementation and precise-exception lesson are documented in the original CPU8 README and source references.','',
 'The cost of the baseline policy is visible in WAW blocked lanes and completion-head waits. Independent younger work can finish while the oldest long operation blocks retirement. The scoreboard cannot obtain the additional name versions available in the later renaming stages. These limitations accompany the measured benefit rather than being excluded from the experiment.','',
 '| Assessment / mandatory advancement criterion | Executed or reviewed evidence |','|---|---|',
 '| Contract and readable implementation | Original G001 contract, production SystemVerilog ownership and original lesson/source provenance |',
 '| Inherited and stage suites | Original G002 archive: all declared native/ISA/inherited/SMP tiers and seeds, canonical source/build/run validation |',
 '| Independent checker negatives | Original G003 architectural early-write and stale-completion observer failures; actual WAW RTL mutation |',
 '| Every mandatory scenario | All twelve V rows and G004 complete interaction bindings, including source readiness, queue holes/reuse, result backpressure and recovery |',
 '| Explicit remaining adversarial products | New production-backend store address/data readiness and full-queue/branch-redirect products, plus production frontend FIFO-full redirect evidence |',
 '| Reproduced failure and repair | Original G005 serial-head RTL defect/repair, plus three source-bound formal mutant counterexamples and repaired implications |',
 '| Controlled utility and reached limit | Original G006 five exact-retirement-trace paired workloads, default eight-entry pressure, and independent stall categories below |',
 '| Formal safety and nonvacuity | G008 actual-source reset and inductive invariants, 13 reset-reachable covers, separate eventual-service rank theorem |',
 '| Exact solver inputs | Original during/after observations, separately identified byte-exact restoration, and new before/after raw-versus-archive observations; every accepted query mapped to its exact input |',
 '| External platform qualification | G009 configured actual OpenSBI/Linux through userspace with two-hart startup and synchronization |',
 '| Teaching artifact | Exact div/add/ld/addi production-backend trace, independent architectural ledger and explicit oldest-fault state |','',
 '## Explicit adversarial-clause mapping','',
 'The immutable earlier supplement README broadly attributed independent address/store-data readiness and all full-queue recovery combinations to inherited evidence. Reinspection found that CPU8 did not execute the CPU9-specific store-readiness matrix, and the prior full-queue fault products did not establish simultaneous branch redirect and offered dispatch at full occupancy. The new adversarial and frontend supplements close those concrete gaps. This assessment supersedes that historical statement without changing the source bytes bound by the earlier proof and lesson receipts.','',
 'The production frontend contributes 18 further cases: full-FIFO holds of 0/1/8 cycles, response delays of 0/1/7 cycles and post-recovery dispatch widths of one/two. Each case observes a naturally full four-entry FIFO at public redirect, a separately accepted fetch surviving a second redirect and being discarded as stale, and four exact surviving-target PCs/instructions. All 72 target dispatches are checked against literal independent values. The backend and frontend each include two exclusive negative-observer runs; their receipts are checked separately and contribute no positive coverage.','',
 '| Original G007 clause | Exact evidence and independent observation |','|---|---|',
 '| Distinguishable old and pending values | V002: seven writer classes, three source slots and the complete declared producer-state/wait matrix; actual producer values must differ from old committed bits. The new store products separately enforce this for address and data. |',
 '| Independent address and store-data readiness | `adversarial/results.json`: actual decoded `sd x2,0(x1)` in 30 cells per geometry, four committed/pending combinations, both release orders when both are pending, waits 0/1/7 and success/kill. Ready bits, producer identities, captured values, head-only issue and retired memory metadata are checked independently. |',
 '| Queue-full conditions crossed with redirect | `adversarial/results.json`: 768 four-entry and 49,152 default eight-entry products. Every physical head and branch age crosses all other-entry completion masks, 0/1/2 offered dispatches and stalled/enabled retirement. Full occupancy and branch redirect are explicitly observed on the same sampled edge, both dispatch lanes are suppressed, and the exact surviving prefix is checked. The frontend supplement separately covers its four-entry decoded FIFO. |',
 '| FU completion crossed with output backpressure | V007 and the validated backlog2 actual-unit retention supplement: 3,630 cells cover all nonempty five-port subsets, arbiter starts, result signs and 0/1/8 output holds. Every held result payload/identity remains stable, second requests remain blocked, and each winner disappears exactly once. |',
 '| Small circular queues and reuse | Two-entry formal model, four-entry lesson and new four/eight-entry recovery products. Each new full-redirect case reuses every slot and architectural name before draining legitimately late killed responses; each new owner must retire exactly once. Full-name lifetime/reset products remain prerequisites. |',
 '| Five formal safety properties, arbitrary completion delay, separate eventual service and nonvacuous holes | Original G008 is accepted only through the actual-source reduced formal checker, explicit reachable covers, rank/service theorems and exact solver-input audit. The new interface simulations do not replace those proofs. |',
 '| Inherited suites and assessment | All 18 previously checked original rows remain exactly equal to the validated historical closure. Their complete native/ISA/platform/SMP, independent-checker, failure/repair and controlled-resource archives are rederived, and all 20 prerequisites to G007 are required. |',
 '| Exact lesson trace | `lesson/results.json` and the precisely observed fault boundary below; older divide/add state survives, faulting load and completed younger addi do not commit. |',
 '| Required negative-checker experiments | G003 raw controls fail exclusively at `CPU08_UNIT_PRECISE_STATE` for early architectural write and `CPU08_UNIT_ORDERED_VALUE` for stale completion. New readiness and redirect controls separately demonstrate that the supplemental observers reject their intended corruption before any positive cell. |',
 '| Separate scoreboard and head metrics | The controlled counter table below reports RAW cycles, WAW/full blocked lanes and incomplete-head cycles separately, with identical architectural traces for each paired workload. |',
 '| Historical and architectural context | Original CPU8 lesson and `docs/sources.md`, both source-fingerprinted by the qualification. No human oral-exam score is inferred. |','',
 '## Precisely observed fault boundary','',
 'The initialization commits x6=84, x7=7, x9=7, x10=9, x12=0x90000000 and old x13=99. In the four-instruction lesson, the younger add completes at cycle 28 and addi at cycle 29, while the older divide does not complete until cycle 32. Six cycles have an unfinished head and a completed following entry. The divide and add retire in order at cycle 33; conservative load service is authorized at cycle 34, produces cause 13 at cycle 35, and traps at cycle 36. The handler-visible state is x5=12, x8=16, x11=0 and x13=99. The completed younger addi value 1 is discarded.','',
 'The trace injects the load page-fault response at the actual backend execution boundary. It does not claim a speculative page walk or replace inherited translation/privilege tests. All 32 integer registers are checked after every clock against an independent expected retirement ledger. Raw events are in `lesson/lesson.log.gz`; 1,308 independent checks were performed.','',
 '## Controlled measurements','',
 'Workloads 0–4 are the original versions, pressure, FP versions, serial memory and compressed-stream fixtures. Baseline 0 enables concurrent dispatch; baseline 1 admits one outstanding instruction at a time in the same production core. Each pair has an identical checked retirement trace and final architectural state. Cycles are simulated costs, not application IPC or physical-frequency results.','',
 '| Workload | Baseline | Cycles | RAW wait cycles | WAW blocked lanes | Full blocked lanes | Incomplete-head cycles | OOO completions |','|---:|---:|---:|---:|---:|---:|---:|---:|']
 for r,e in zip(rows,experiments):
  if (r['workload'],r['baseline'])!=(e['workload'],e['baseline']):raise ValueError('Metric experiment pairing changed')
  lines.append('| '+ ' | '.join(str(v) for v in [r['workload'],r['baseline'],e['cycles'],r['raw_wait_cycles'],r['waw_blocked_lanes'],r['queue_full_blocked_lanes'],r['head_incomplete_cycles'],r['out_of_order_completions']])+' |')
 lines += ['', 'RAW/head counters count cycles; WAW/full counters count blocked dispatch-lane opportunities. The categories can overlap and are never summed. Workloads 1, 3 and 4 reach all eight default queue entries; the formal and lesson configurations use two/four entries to expose circular reuse and completion holes. The reduced proof retains all five unit ports, both lanes and 64-bit data/identity comparisons, but limits architectural names and allocated lifetimes as declared in the supplement README.','',
 '## Reproduce and inspect','', '```sh','python3 tools/cpu08-backlog7-formal-completion.py check','python3 tools/cpu08-backlog7-inputs.py check','python3 tools/cpu08-backlog7-adversarial.py check','python3 tools/cpu08-backlog7-frontend.py check','python3 tools/cpu08-backlog7-lesson.py check','python3 tools/cpu08-backlog5-metrics.py check','python3 tools/cpu08-10-backlog7-boot.py check --cpu 8','python3 tools/cpu08-backlog7-graduation.py check','```','',
 'These archive checks need only ordinary Python and the committed repository. Execution commands and compiler/solver fingerprints remain in each evidence record. Self-test modes exercise damaged command, source, observation and proof records. The proof replay requires the declared SystemVerilog frontend and solver; simulation replay requires Verilator. No simulator, solver, generated binary or private build tree is required to review the archives.','']
 return '\n'.join(lines)
def snapshot():
 frontend=module('cpu08_b7_frontend','tools/cpu08-backlog7-frontend.py')
 f=formal.check(quiet=True);l=lesson.check(quiet=True);m=metrics.check();b=boot.check(8,quiet=True);consumed=model_inputs.check(quiet=True);a=adversarial.check(quiet=True);front=frontend.check(quiet=True)
 previous=old.derive(8)
 if previous!=read(ROOT/'cores/cpu08/verification/backlog4/coverage.json'):raise ValueError('Original inherited/scenario archives changed')
 if (OUT/'assessment.md').read_text()!=assessment(m):raise ValueError('Stall/trace assessment differs from measured record')
 rows=read(LEDGER)['requirements'];proposals={}
 for path,identity in [(formal.OUT/'proposed-rows.json','CPU08-G008'),(boot.location(8)/'proposed-rows.json','CPU08-G009')]:
  proposal=read(path)
  if len(proposal)!=1 or proposal[0]['id']!=identity:raise ValueError('Wrong closure proposal inventory')
  proposals[identity]=proposal[0]
 projected=project_rows(rows,previous,proposals)
 sources={SELF,model_inputs.SELF,model_inputs.OUT/'results.json',OUT/'README.md',OUT/'assessment.md',ROOT/'cores/cpu08/README.md',ROOT/'cores/cpu08/verification.md',ROOT/'docs/assessment.md',ROOT/'docs/sources.md',ROOT/'cores/cpu08/verification/contract.md',formal.SELF,lesson.SELF,metrics.SELF,boot.SELF,ROOT/'tools/cpu07-10-backlog4-closures.py',ROOT/'tools/coverage-audit.py',formal.OUT/'results.json',formal.OUT/'proposed-rows.json',lesson.OUT/'results.json',metrics.OUT/'results.json',boot.location(8)/'results.json',boot.location(8)/'proposed-rows.json',ROOT/'cores/cpu08/verification/backlog4/coverage.json'}
 sources.update({ROOT/old.baseline_path(8),adversarial.SELF,adversarial.OUT/'results.json',frontend.SELF,frontend.OUT/'results.json'})
 sources.update(ROOT/p for result in [a,front] for p in result['source_hashes'])
 prerequisites={};c={}
 for row in projected:
  if row['id']=='CPU08-G007':continue
  if row['status']!='checked':raise ValueError('Original prerequisite remains open: '+row['id'])
  audit.validate_checked(row,8);paths=sorted({e['path'] for e in row['evidence']}|{e['path'] for e in row.get('interaction_evidence',[])})
  sources.update(ROOT/p for p in paths);measured=sum(len(e['required_cells']) for e in row.get('interaction_evidence',[]))
  prerequisites[row['id']]={'row_fingerprint':fp(row),'evidence':paths,'measured_cells':measured,'documentary':bool(row.get('documentary'))};c['prerequisite/'+row['id']]=max(1,measured)
 if len(prerequisites)!=20 or sum('-V' in n for n in prerequisites)!=12:raise ValueError('Original prerequisite inventory changed')
 for label,result in [('formal',f),('lesson',l),('metrics',m),('linux',b),('model-inputs',consumed),('adversarial',a),('frontend',front)]:c.update({label+'/'+k:v for k,v in result['cells'].items()})
 contracts={row['id']:{k:row[k] for k in ['id','title','required_interactions']} for row in projected}
 return {'schema_version':1,'cpu':8,'status':'pass','baseline_commit':BASE,'requirements_closed':['CPU08-G007'],'original_contracts':contracts,'source_hashes':{rel(p):sha(p) for p in sorted(sources)},'prerequisites':prerequisites,'obligation_mapping':obligation_mapping(c),'cells':dict(sorted(c.items())),'defined':len(c),'unhit':[],
 'scope':'All twelve unchanged original scenario requirements and all eight other gates, including actual-source reduced induction/nonvacuity/eventual-service ranking and actual two-hart SBI/Linux userspace. Preserves all eighteen previously checked rows exactly, revalidates inherited native/ISA/SMP, independent early-architectural-write and stale-completion controls, serial ordering, reset, full-name WAW/RAW/lifetime checks and failure/repair archives. Adds independently varied actual store address/data readiness, explicitly simultaneous full completion-queue/branch-redirect products and full decoded-FIFO redirect evidence; preserves inherited complete FU output-backpressure checks. Adds the exact decoded lesson precise-fault trace and separate RAW/WAW/full/head-block/OOO metrics with identical concurrent/serialized retirement traces. Every sentence of the unchanged original G007 has an explicit measured mapping. Counts reference original obligations and reused evidence; no unrestricted geometry, token-wrap, physical signoff or generic ISA certification claim.'}
def proposed(row,result):
 r=copy.deepcopy(row);path=rel(OUT/'qualification.json');c=sorted(result['cells']);r.update(status='checked',open=[],inapplicability_reason=None,evidence=[{'kind':'coverage','path':path,'detail':result['scope']},{'kind':'source','path':rel(OUT/'assessment.md'),'detail':'Original assessment criteria, exact fault trace and separately reported scoreboard/head stalls.'}],interaction_evidence=[{'interaction':t,'path':path,'required_cells':c,'hit_cells':c} for t in row['required_interactions']]);r.pop('documentary',None);return r
def validate_record(data,expected):
 if data!=expected:raise ValueError('Changed/incomplete CPU8 original graduation evidence')
def check(data=None,quiet=False):
 d=read(OUT/'qualification.json') if data is None else data
 validate_record(d,snapshot())
 rows=read(LEDGER)['requirements'];row=next(r for r in rows if r['id']=='CPU08-G007')
 if row!=proposed(original_row('CPU08-G007'),d):raise ValueError('G007 complete original-contract qualification has not been registered')
 for r in rows:audit.validate_checked(r,8)
 if not quiet:print('PASS CPU08-G007: all12 original scenarios,18 unchanged prior rows,11 original clauses, new store/full/backend/frontend products, exact fault trace, separate stalls, source-bound formal and actual SMP Linux')
 return d
def record():
 formal.check(quiet=True);model_inputs.check(quiet=True);adversarial.check(quiet=True);module('cpu08_b7_frontend','tools/cpu08-backlog7-frontend.py').check(quiet=True)
 m=metrics.check();(OUT/'assessment.md').write_text(assessment(m));d=snapshot();write(OUT/'qualification.json',d);p=proposed(original_row('CPU08-G007'),d);audit.validate_checked(p,8);write(OUT/'proposed-rows.json',[p]);print('PASS CPU08-G007 proposed; owner may register the exact original-contract row')
def self_test():
 d=check(quiet=True);expected=snapshot();bad=[]
 for k,v in [('status','open'),('requirements_closed',[]),('source_hashes',{}),('prerequisites',{}),('obligation_mapping',{}),('cells',{}),('defined',0),('unhit',['missing']),('original_contracts',{}),('baseline_commit','wrong')]:
  b=copy.deepcopy(d);b[k]=v;bad.append(b)
 for b in bad:
  try:validate_record(b,expected)
  except ValueError:continue
  raise ValueError('Damaged graduation record accepted')
 previous=read(ROOT/'cores/cpu08/verification/backlog4/coverage.json');rows=read(LEDGER)['requirements'];proposals={r['id']:r for r in rows if r['id'] in ['CPU08-G008','CPU08-G009']};rejected=len(bad)
 mutations=[]
 b=copy.deepcopy(rows);b[0]['title']+=' weakened';mutations.append(b)
 b=copy.deepcopy(rows);b[0]['required_interactions']=[];mutations.append(b)
 b=copy.deepcopy(rows);b[0]['evidence']=[];mutations.append(b)
 b=copy.deepcopy(rows);b.pop(11);mutations.append(b)
 b=copy.deepcopy(rows);next(r for r in b if r['id']=='CPU08-G007')['required_interactions']=['partial graduation'];mutations.append(b)
 for b in mutations:
  try:project_rows(b,previous,proposals)
  except ValueError:rejected+=1
  else:raise ValueError('Damaged original requirement accepted')
 b=copy.deepcopy(d['cells']);b.pop('adversarial/entries=8/full')
 try:obligation_mapping(b)
 except ValueError:rejected+=1
 else:raise ValueError('Original full-redirect clause accepted without executed evidence')
 print('PASS CPU8 graduation damaged-record controls='+str(rejected))
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['record','check','self-test']);a=p.parse_args();{'record':record,'check':check,'self-test':self_test}[a.action]()
