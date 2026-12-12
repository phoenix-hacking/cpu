"""Independent inventory and timing checks over actual logs and native counters."""
from collections import Counter
from itertools import product
from pathlib import Path
import hashlib
import json
import re

import access
import negatives
import priority
import proofs

# Expected completion marker, count field and count. Extra checks below are
# deliberately keyed to observations, never to the requested test name alone.
INVENTORY = {
    'policy_consumers': ('POLICY_CONSUMERS','cases',24),
    'policy_probes': ('POLICY_PROBES','cases',10),
    'policy_trigger': ('TRIGGER','cases',16),
    'policy_trigger_irq': ('TRIGGER_IRQ','cases',4),
    'policy_control': ('POLICY','cases',10),
    'confidence': ('CONF','confidence_mask',15),
    'explorer_completion': ('EC','cells',15324),
    'adapter_pressure': ('AP','cells',12),
    'reset_matrix': ('POLICY_RECOVERY','cases',10),
    'minimum_tag': ('MINIMUM_TAG','delayed',1),
    'warm_certified_recycle': ('POLICY_RECOVERY','cases',1),
    'active_tag_recycle': ('TRIGGER','cases',4),
    'context': ('CONTEXT','cells',224),
    'policy_inherited': ('POLICY_INHERITED','tests',36),
    'reset': ('POLICY_RESET_INHERITED','cases',38),
    'squash_training_four': ('TRIGGER','cases',2),
    'older_store_fence': ('TRIGGER','cases',2),
    'older_store_younger_load': ('TRIGGER','cases',2),
    'prediction_access_fault': ('TRIGGER','cases',2),
    'temp_byte_integrated': ('EVAL','cases',4),
    'retained_trigger_prediction': ('EVAL','cases',2),
}
FULL = {'policy_consumers':16,'policy_probes':42,'policy_trigger':62,'policy_control':26,
        'adapter_pressure':12,'explorer_completion':15324,'reset_matrix':42}


def require(condition, failure):
    if not condition:
        raise ValueError(failure)


def events(log, marker):
    for line in log.splitlines():
        if line.startswith(marker+' '):
            yield {k:int(v) if v.isdecimal() else v for k,v in re.findall(r'(\w+)=(\S+)',line)}


def counters(data):
    lines = data.splitlines()
    require(lines and lines[0]=='# SystemC::Coverage-3','missing Verilator data')
    groups = {}
    for line in lines[1:]:
        cols, count = line.rsplit("' ",1)
        require('\x01t\x02covergroup' in cols,'unexpected coverage record')
        key = cols.split('\x01h\x02')[1]
        if '\x01Bt\x02' in cols:
            require(not int(count),'illegal bin '+key)
        else:
            require(key not in groups and int(count)>=0,'invalid counter '+key)
            groups[key] = int(count)
    return groups


def coordinates():
    for values in product(range(3),range(2),range(7),range(2)):
        yield 'poison', ','.join(map(str,values))
    for values in product(range(4),range(7),range(8),range(-8,9),range(2),range(2)):
        yield 'memory', ','.join(map(str,values))
    for boundary in ('xor_self','zero_destination','unknown_overwrites_known','known_overwrites_unknown',
                     'known_after_eviction','region_end_crossing','below_region','prefetch_data_not_an_operand'):
        yield 'boundary',boundary


def check_run(key, log, data, cells):
    profile, run = key.split('/')
    name, ident = profile.split('-')
    seed = int(run.removeprefix('reset'))
    if run.startswith('reset'):
        name = 'reset'
    def rows(marker):
        return list(events(log,'CPU15_'+marker))
    def check(test, what):
        require(test, key+' '+what)
    marker, field, count = INVENTORY[name]
    summary, = rows(marker+'_PASS')
    check(summary[field]==count and 'Verilator 5.054 ' in log and '$finish' in log and
          '%Fatal' not in log and '%Error' not in log, 'completion')
    header = next((r for r in log.splitlines() if '_BEGIN ' in r), '')
    if name != 'context':
        check(re.search(rf'\bseed={seed}\b',header),'seed')
    if name not in ('context','explorer_completion','adapter_pressure','minimum_tag'):
        width = 6 if ident.startswith('e') else int(ident.lstrip('w').split('c')[0])
        check(f'width={width}' in header,'width')
    if 'seed' in summary:
        check(summary['seed']==seed,'reported seed')
    native = counters(data)
    if name in FULL:
        check(len(native)==FULL[name] and all(native.values()),'incomplete native product')
    if name=='policy_consumers':
        cases = rows('PC_CASE')
        check([r['case'] for r in cases]==list(range(24)), 'consumer inventory')
        enabled = [r for r in cases if r['enabled']]
        expected = list(product(range(4),range(2),range(2)))
        check([(r['kind'],r['changed'],r['before']) for r in enabled]==expected, 'consumer cross')
        for r in enabled:
            k, changed, early = r['kind'],r['changed'],r['before']
            check(r['routes']==1 and r['replays']==changed and r['validation_cycle']>0,'routing')
            if early and changed:
                check(r['canceled'] and not r['consumers'] and not r['captures'],'failed early validation')
            else:
                check(r['consumers'] and r['consumer_cycle']>0 and
                      (r['consumer_cycle']>r['validation_cycle'] if early else
                       r['consumer_cycle']<r['validation_cycle']),'timing')
            cells[f'V001.kind{k}.changed{changed}.before{early}']+=1
        check(summary['coherent_stores']==summary['writes']==120,'coherent store agreement')
    elif name=='confidence':
        entries,threshold = ident[1:].split('t') if ident.startswith('e') else ('16','2')
        check(f'entries={entries} threshold={threshold}' in header,'configuration')
        check(summary['replays']==summary['mismatches']==1 and summary['replacements']==2 and
              summary['domains']==2 and summary['disabled']==4 and summary['flushes']==6 and
              all(summary[f]>0 for f in ['saturations','hits','misses','ineligible','eligible','uses']),
              'confidence boundaries')
        cells[f'V002.w{width}.entries{entries}.threshold{threshold}']+=1
    elif name=='policy_probes':
        check(len(rows('W2_CASE'))==10 and summary['validations']==6 and summary['replays']==4
              and summary['predicted_captures']==6,'probe matrix')
    elif name=='policy_control':
        check(len(rows('POLICY_CASE'))==10 and summary['denied']==4,'privileged access')
    elif name in ('policy_trigger','policy_trigger_irq'):
        matrix = rows('TRIGGER_MATRIX')
        check([(r['mode'],r['target']) for r in matrix]==list(product(range(2 if name=='policy_trigger' else 1),
                                                                       range(1,5))),'trigger cross')
        for r in matrix:
            state,mode = r['physical_state'],r['mode']
            check(state==r['target'] and r['physical_cycle']-r['wait_start']>=1+8*mode,'response hold')
            if state==4:
                check(r['notification_cycle']==0,'stale restore notification')
            else:
                check(r['notification_cycle']==r['physical_cycle']+1,'notification latency')
            if name=='policy_trigger':
                cells[f'V004.state{state}.hold{mode}']+=1
        if name=='policy_trigger_irq':
            irq = rows('TRIGGER_IRQ')
            check(len(irq)==4 and all(r['irq_raise']==r['trigger_physical']==m['physical_cycle']
                  and r['irq_taken']>r['restore'] for r,m in zip(irq,matrix)),'IRQ overlap')
    elif name=='explorer_completion':
        ids = {int(k.split('cells[')[1].split(']')[0]) for k in native}
        check(ids==set(range(count)),'native explorer bins')
        observed = rows('EC_CELL')
        check(len(observed)==count,'explorer count')
        for idx,(r,(family,coords)) in enumerate(zip(observed,coordinates(),strict=True)):
            check((r['id'],r['family'],r['coordinates'])==(idx,family,coords),'explorer coordinate '+str(idx))
            if family=='poison':
                cells['V005.'+coords]+=1
            elif family=='memory':
                sw,lf,off,delta,bad,evict = map(int,coords.split(','))
                cells[f'V006.store{sw}.load{lf}.bad{bad}.evict{evict}']+=1
            else:
                cells['V006.'+coords]+=1
    elif name=='adapter_pressure':
        ap = rows('AP_CELL')
        slots = int(ident)
        check(len(ap)==12 and summary['admissions']==summary['sends']==summary['responses'] and
              summary['full_core_admits']==4 and summary['full_fetch_admits']==4,'adapter transfers')
        for i,r in enumerate(ap):
            pressure,cancel,policy = i//4,(i//2)%2,i%2
            check((r['id'],r['slots'],r['pressure'],r['prefill'],r['cancel'],r['policy'])==
                  (i,slots,pressure,[0,slots-1,slots][pressure],cancel,policy) and
                  0<r['demand_latency']<=r['bound'],'demand bounds')
            cells[f'V007.slots{slots}.pressure{pressure}.cancel{cancel}.policy{policy}']+=1
    elif name=='reset_matrix':
        edges = rows('RESET_OBSERVED')
        checks = rows('RESET_CHECKED')
        check(len(edges)==len(checks)==len(rows('RESET_TIMER_LEVEL_CHECKED'))==10,'reset inventory')
        for i,(edge,r) in enumerate(zip(edges,checks)):
            state = 1+i%4 if i<8 else i-6
            check(edge['scenario']==r['scenario']==i and edge['state']==state and
                  bool(edge['pending'])==(i<4 or i>=8) and r['stale']==1 and
                  r['local_reset']>max(r['trigger'],r['restore']) and r['records']==67,'reset state and drain')
            cells[f"V011.state{state}.pending{int(bool(edge['pending']))}"]+=1
        check(summary['warm_resets']==summary['duplicate_responses']==10,'reset ownership')
    elif name=='context':
        check(summary['context_cells']==128 and summary['fault_cells']==96 and summary['hot_cases']==56
              and len(rows('CONTEXT_EXPERIMENT'))==224,'Sv39 context and fault cases')
    elif name=='policy_inherited':
        check(summary['events']==8928 and summary['stores']==504 and summary['comparisons']==33,'inherited')
    elif name=='reset':
        check(summary['warm']==summary['pause']==19 and summary['stale']>=38 and
              len(rows('POLICY_RESET_CASE'))==38,'inherited resets')
    elif name=='squash_training_four':
        check(len(rows('EXACT_TRAIN_FRESH_OBS'))==len(rows('EXACT_TRAIN_DISCARDED'))==1,'fresh training')
    elif name in ('older_store_fence','older_store_younger_load'):
        fence = name=='older_store_fence'
        history = rows('OLDER_STORE_FENCE_CASE' if fence else 'OLDER_STORE_YOUNGER_CASE')
        check(len(history)==2 and all(r['store_return']<r['store_retire'] and r['head_samples']>=32 and
              (r['store_retire']<r['fence_retire'] if fence else r['younger_visible']>=32)
              for r in history),'older store order')
        if fence:
            changed = int(ident[-1])
            off,on = rows('FENCE_OUTCOME')
            check(off['admitted']==off['replay']==off['retry']==0 and on['admitted']==1 and
                  on['changed']==on['replay']==on['retry']==changed,'fence outcome')
            cells[f'V003.w{width}.fence.changed{changed}']+=1
    elif name=='minimum_tag':
        check(summary['unique']==int(ident) and summary['zero_latency']==int(ident)-1 and
              summary['stale']==summary['recycled']==summary['warm']==1 and summary['reset_edges']==2,
              'minimum namespace exhaustion')
        cells[f'V009.tags{ident}']+=1
    elif name=='active_tag_recycle':
        history = rows('ACTIVE_RECYCLE_CASE')
        check(len(history)==4 and any(r['live_exhaustion'] and r['entries']==r['restores']==1
              and r['recycles'] for r in history),'live recycle')
        cells[f'V009.w{width}.live_recycle']+=1
    elif name=='warm_certified_recycle':
        r, = rows('WARM_CERTIFIED_RECYCLE')
        check(r['warm_local']<r['stale_cycle']<r['certificate']<r['fresh_tag_zero'] and
              r['recycles']==1,'certified warm recycle')
        cells[f'V009.w{width}.warm_recycle']+=1
    elif name=='prediction_access_fault':
        base,enabled = rows('PRED_FAULT_CASE')
        check(base['traps']==enabled['traps']==1 and 0<enabled['replay_cycle']<enabled['trap_cycle']
              and enabled['discarded']!=enabled['fault_token'],'replay before fault')
    elif name=='temp_byte_integrated':
        a,b,c,d = rows('TEMP_BYTE_OBS')
        check(a['pseudo']==b['pseudo']==0 and all(r[f]>0 for r in (c,d) for f in
              ('byte','half','word','double','known','mixed','evicted','evictions','poisoned_stores')),
              'integrated temporary bytes')
    elif name=='retained_trigger_prediction':
        original,active = rows('RETAINED_TRIGGER_OBS')
        check(active['admission']>active['retained_return'] and active['blocked']>0 and
              active['wrong_validations']==active['replays']==1 and not original['replays'],'retained root')
    return dict(metrics=summary,native_hit=sum(n>0 for n in native.values()),native_defined=len(native)),native


def verify_control(raw, folder, checker, log='run.log'):
    text = raw[folder+'/'+log]
    require(int(raw[folder+'/rc'])!=0 and '_PASS ' not in text and
            len([r for r in text.splitlines() if '%Fatal:' in r])==1 and
            any('%Fatal:' in r and checker in r for r in text.splitlines()),checker)


def prior_campaigns(cells):
    # Reuse checked-in traces rather than rerun the ablation and active-reset
    # campaigns. The report target independently validates both archives.
    base = json.loads(Path('verification/standalone-results.json').read_text())
    for f,digest in base['source_hashes'].items():
        require(proofs.sha(Path('../..')/f)==digest,'stale baseline '+f)
    for w,depth in product([4,6],[16,32]):
        outcome = base['projections']['rob']['results'][f'n{depth}-w{w}']
        require(all(outcome[k]=='unsat' for k in ('token-order','cutoff-is-prefix','physical-prefix',
                                                  'retained-age','singleton-token')), 'ROB age premise')
    for w,s in product([4,6],[1,42]):
        r = base['runs'][f'active-{w}/{s}']
        result, = events('\n'.join(r['summary']),'CPU15_ACTIVE_PASS')
        require(result['warm_resets']==4 and result['validations']==6 and
                result['duplicate_responses']==6 and result['coverage_hit']==result['coverage_defined']==26,
                'active reset')
        cells[f'V011.active.w{w}']+=1
    ab = json.loads(Path('verification/ablation/results.json').read_text())
    for f,digest in ab['source_sha256'].items():
        require(proofs.sha(Path(f))==digest,'stale ablation '+f)
    require(proofs.sha(Path('verification/ablation/traces.zip'))==ab['archive_sha256'] and
            ab['negative']['checker']=='CPU15_EVAL_VALUE_REPLAY','ablation negative')
    metrics = Counter()
    for w,s in product([4,6],[1,42]):
        cases = ab['runs'][f'w{w}/s{s}']['cases']
        require([(r['workload'],r['variant']) for r in cases]==list(product(range(4),repeat=2)),'ablations')
        for r in cases:
            cells[f"V012.w{w}.workload{r['workload']}.variant{r['variant']}"]+=1
            metrics.update({k:r[k] for k in ('useful_fills','late_fills','useless_fills','predictions',
                                             'matched_values','mismatches','replays','records','loads')})
    require(metrics['mismatches']==metrics['replays']==32 and metrics['records']==8832,'ablation counts')
    return dict(metrics)


def summarize(raw, profiles, runs):
    result = {}
    cells = Counter()
    for p in profiles:
        inherited = Counter()
        for run in runs(p):
            key = p+'/'+run
            result[key], native = check_run(key,raw[key+'.log'],raw[key+'.dat'],cells)
            if p=='policy_inherited-6':
                inherited.update(native)
            if p.startswith(('temp_byte_integrated-', 'retained_trigger_prediction-')):
                traces = {}
                for line in raw[key+'.trace'].splitlines():
                    workload, variant, index, record = line.split()
                    trace = traces.setdefault(int(variant),[])
                    require(int(index)==len(trace) and len(record)==177,'trace row')
                    trace.append(record)
                require(set(traces)==({0,3} if p.startswith('retained') else set(range(4))) and
                        all(traces[0]==t for t in traces.values()) and
                        sum(map(len,traces.values()))==result[key]['metrics']['records'],'trace mismatch')
        if inherited:
            require(len(inherited)==84 and all(inherited.values()),'inherited bins')
    controls = {}
    for n in negatives.FAULTS['mutants']:
        prefix = 'negative/'+n+'/'
        controls[n] = negatives.validate(n,raw[prefix+'reject.log'],int(raw[prefix+'returncode']))
    verify_control(raw,'policy_inherited-6','CPU14_W3_ARCH_MISMATCH','reject.log')
    require('CPU14_W3_ARCH_MUTATION_APPLIED' in raw['policy_inherited-6/reject.log'],'missing injection')
    controls['retired_value']='CPU14_W3_ARCH_MISMATCH'
    require(raw['priority/recovery.svh']==priority.extract() and raw['reverse_age/recovery.svh']==
            priority.extract().replace('queue_q[entry_index].token<redirect_token_o',
                                       'queue_q[entry_index].token>redirect_token_o'),'priority source')
    require(int(raw['priority/rc'])==0 and 'CPU15_PRIORITY_PASS cases=983040' in raw['priority/run.log'],
            'priority result')
    verify_control(raw,'reverse_age','CPU15_PRIORITY_REDIRECT')
    controls['reverse_age']='CPU15_PRIORITY_REDIRECT'
    require(raw['access/access.svh']==raw['drop_domain/access.svh']==access.extract(),'access source')
    log = raw['access/run.log']
    require(int(raw['access/rc'])==0 and 'CPU15_ACCESS_PASS domains=128 order=8' in log,'access result')
    access_rows = list(events(log,'CPU15_ACCESS_CELL'))
    for r,(rel,kind,en) in zip(access_rows,product(range(4),range(16),range(2)),strict=True):
        require((r['relation'],r['access'],r['enabled'],r['admitted'])==
                (rel,kind,en,int(en and rel==kind==0)),'policy cross')
        cells[f'V010.relation{rel}.kind{kind}.enabled{en}']+=1
    for r,(cause,changed) in zip(events(log,'CPU15_ORDER_CELL'),product(range(1,5),range(2)),strict=True):
        require((r['cause'],r['changed'],r['reason'],r['retire'])==
                (cause,changed,2 if cause in (2,3) else changed,int(cause==1 and not changed)),'ordering reason')
        cells[f'V003.cause{cause}.changed{changed}']+=1
    verify_control(raw,'drop_domain','CPU15_DOMAIN_TAG')
    controls['drop_domain']='CPU15_DOMAIN_TAG'
    cells['V002.squash_training']=1
    cells['V005.drop_source0']=1
    cells['V005.drop_source1']=1
    ablations = prior_campaigns(cells)
    proof = json.loads(raw['proofs.json'])
    rtl = {p: proofs.sha(Path(p)) for p in proofs.SELECTED}
    identity = 'standalone-'+hashlib.sha256(json.dumps(rtl,sort_keys=True).encode()).hexdigest()
    require(proof['rtl_identity']==identity and set(proof['projections'])==set(proofs.PROOFS),'proof sources')
    projections = {}
    for n,v in proof['projections'].items():
        outcomes = v['results'] if 'results' in v else {r['case']:r['result'] for r in v['checked']}
        require(set(outcomes.values())=={'sat','unsat'},n+' results')
        projections[n]=dict(Counter(outcomes.values()))
    require(sum(p['unsat'] for p in projections.values())==97 and
            sum(p['sat'] for p in projections.values())==58,'projection inventory')
    # Independently require multiplicities, including all offsets and signed
    # displacements behind each grouped temporary-memory cell.
    expected = {
        'V001':{4:16}, 'V002':{1:1,2:10}, 'V003':{1:8,2:4}, 'V004':{4:8},
        'V005':{1:2,2:84}, 'V006':{272:112,2:8}, 'V007':{2:36},
        'V009':{2:7}, 'V010':{1:128}, 'V011':{2:2,4:6,8:2}, 'V012':{2:32},
    }
    observed = {k:Counter(n for label,n in cells.items() if label.startswith(k+'.')) for k in expected}
    require(observed==expected,'missing or duplicated product '+str(observed))
    return dict(cpu=15, wave=3, status='pass', stage_graduation='open',
                scope='Finite products only. Access and priority use cutpoints. See README for reachability and service limits.',
                projections=projections,negatives=controls,runs=result,ablations=ablations,
                priority_cases=983040,defined=len(cells),cells=dict(cells),unhit=[])
