"""SMT-LIB projections of the release guard and qualified recovery events.

All environment inputs are free each step. No minimum response time, fairness
or fixed upper bound on the number of requests is needed for these properties.
"""
from itertools import combinations
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]


def bindings():
    for cpu in (15, 16):
        top = ROOT/f'cores/cpu{cpu}/rtl'
        impl = top if cpu==15 else top/'scalar'
        core = impl/('cpu15_core.sv' if cpu==15 else 'cpu16_ooo.sv')
        for file, terms in [
            (top/f'cpu{cpu}_guarded_core.sv', [
                'next_q > TOKEN_LIMIT - BUNDLE', "next_q <= 64'd1", 'next_q <= next_q + accepted',
                "accepted += 64'(allocation_o[lane].valid)", 'quiesce_i || token_exhausted_o || fence_q',
                'runahead_response_o.owner == demand_owner_q',
                'pending_q <= (pending_q || runahead_debug_o.entry) && !returned',
                'fence_q <= (fence_q || (pending_q && runahead_debug_o.restore)) && !returned']),
            (core, ['admission_stop_o=quiesce_i||warm_reset_i', 'ra_barrier=ra_active||ra_enter',
                    'admitted_dispatch_valid=(admission_stop_o||ra_barrier)', '.dispatch_valid_i(admitted_dispatch_valid)',
                    '.flush_i(ra_enter||ra_restore)', 'ra_restore=ra_restore_valid&&empty',
                    '!value_prediction_busy&&ra_head.valid', 'ra_trigger=ra_trigger_q&&ra_active',
                    'ra_trigger_q<=ra_active&&!ra_restore&&runahead_response_o.valid',
                    'ra_controller_rst_q&&ra_scope&&ra_state==0&&!admission_stop_o']),
            (impl/'cpu15_replay_backend.sv', [
                'token_q<=1;', 'token_d=token_q;', 'token_d=token_d+1;', 'token_q<=token_d;',
                'if(dispatch_valid_i[lane]&&can_accept)', 'allocation_o[lane].token=token_d',
                'if(flush_i||retire_flush)begin', 'if(entry_index>=0&&writeback_enable_i&&!flush_i&&!retiring_flush',
                'prediction_head.owner.token=queue_q[head_q].token', 'blocked=flush_i||!value_retirement_allow']),
            (impl/'cpu15_replay_control.sv', ['active_q<=1;owner_q<=head_i.owner',
                'alloc_valid=enable_i&&head_i.valid&&head_i.eligible&&!head_i.done',
                'replay_valid_o=active_q&&tracker_replay_valid', 'actual_seen_q&&actual_match_q&&!actual_fault_q'])]:
            raw = ''.join(file.read_text().split())
            for term in terms:
                if ''.join(term.split()) not in raw:
                    raise ValueError(f'RTL binding changed: {file.name} {term}')


def queries():
    bindings()
    lines = ['(set-logic QF_BV)', '(define-sort T () (_ BitVec 64))']
    expected = {}
    def ask(name, condition, answer='unsat'):
        if name in expected:
            raise ValueError(name)
        expected[name] = answer
        lines.extend([f'(echo "{name}")', '(push)', f'(assert {condition})', '(check-sat)', '(pop)'])

    # A single induction step over the full range, including the very last
    # bundle. n is the current backend counter, m the release mirror.
    lines.append('''(declare-const n T) (declare-const m T) (declare-const k T)
(declare-const lim T) (declare-const old T) (declare-const lane T)
(define-fun z () T (_ bv0 64))
(define-fun one () T (_ bv1 64))
(define-fun step () T (bvadd n k))
(define-fun fresh () T (bvadd n lane))
(define-fun stop ((w T)) Bool (or (bvule lim w) (bvugt m (bvsub lim w))))''')
    for w in (4,6):
        width = f'(_ bv{w} 64)'
        lines.append(f'''(push)
(assert (and (= n m) (bvuge n one) (bvule n lim) (bvule k {width})))
(define-fun halt{w} () Bool (stop {width}))''')
        ask(f'w{w}-unguarded-wrap', f'(and (= lim (bvnot z)) (bvult step n) (= k {width}))','sat')
        lines.append(f'(assert (=> halt{w} (= k z)))')
        ask(f'w{w}-counter-step','(or (bvult step n) (bvugt step lim) (distinct step (bvadd m k)) (= step z))')
        ask(f'w{w}-fresh-after-squash',
            '(and (bvult old n) (bvult lane k) (or (bvule fresh old) (bvuge fresh step)))')
        ask(f'w{w}-hold-until-reset',f'(and halt{w} (distinct step n))')
        ask(f'w{w}-last-bundle',f'(and (= lim (bvnot z)) (= k {width}) (= step lim))','sat')
        ask(f'w{w}-reset-base',f'(and (bvugt lim {width}) (bvugt one (bvsub lim {width})))')
        lines.append('(pop)')

    # RA is active from entry until accepted restore. ROB and valuation
    # state are over-approximated by may-live bits. No assume on the state
    # of the frontend, the latency of the provider, or interrupt arrival.
    for sym in ('active pending fence live cohort enter restore ack dispatch keep admit keepvp '
                'completion failed fault intr retire registered physical same class0').split():
        lines.append(f'(declare-const {sym} Bool)')
    lines.append('''(define-fun inv ((a Bool) (p Bool) (f Bool) (l Bool) (v Bool)) Bool
  (and (=> p (or a f)) (=> f (and p (not a))) (=> (or a f) (and (not l) (not v)))
       (=> v l)))
(define-fun next-active () Bool (or enter (and active (not restore))))
(define-fun next-pending () Bool (and (or pending enter) (not ack)))
(define-fun next-fence () Bool (and (or fence (and pending restore)) (not ack)))
(define-fun alloc () Bool (and dispatch (not (or enter active fence))))
(define-fun next-live () Bool (or alloc (and live keep (not (or enter restore)))))
(define-fun next-cohort () Bool (and next-live live (not (or active enter restore))
                                    (or (and cohort keepvp) admit)))
(assert (= ack (and physical class0 same)))
(assert (=> enter (and live (not (or active cohort fence ack)))))
(assert (=> restore (and active (not live))))''')
    ask('reset-base','(not (inv false false false false false))')
    lines.append('(assert (inv active pending fence live cohort))')
    ask('entry-through-late-accept','(not (inv next-active next-pending next-fence next-live next-cohort))')
    ask('wrong-owner-cannot-release','(and pending physical (not same) (not next-pending))')
    ask('restore-and-accept','(and pending restore ack (not next-fence))','sat')
    ask('late-return','(and fence pending ack (not active))','sat')
    ask('missing-fence-control','(and pending restore (not ack) (not (inv next-active next-pending false next-live next-cohort)))','sat')
    # Qualify branch requests at provisional acceptance, before age choice.
    # Precise synchronous and asynchronous redirects use the same retirement
    # lane. An asserted, unserviced IRQ is not an interrupt redirect.
    lines.append('''(define-fun V () Bool (and cohort failed))
(define-fun flush () Bool (and retire live fault (not V) (not enter)))
(define-fun B () Bool (and live completion (not flush) (not enter)))
(define-fun TSync () Bool (and flush (not intr)))
(define-fun I () Bool (and flush intr))
(define-fun P () Bool (and pending ack))
(define-fun R () Bool (and registered active))
(declare-const head-age T) (declare-const b-age T) (declare-const v-age T)
(assert (=> V (= v-age head-age)))
(assert (=> B (bvuge b-age head-age)))
(assert (=> (and B V) (distinct b-age v-age)))''')
    events = ['B','V','TSync','I','P','R']
    for event in events:
        ask('witness-'+event, event,'sat')
    for a,b in combinations(events,2):
        if (a,b)==('P','R'):
            continue  # alternate observations of the trigger
        if (a,b)==('B','V'):
            ask('B-before-V','(and B V (bvult b-age v-age))')
            ask('V-before-B','(and B V (bvult v-age b-age))','sat')
        else:
            ask(a+'-'+b,f'(and {a} {b})')
    for trigger in ['P','R']:
        for first,second in [('b','v'),('v','b')]:
            ask(f'all-{trigger}-{first}-first',f'(and B V TSync I {trigger} (bvult {first}-age {second}-age))')
    return '\n'.join(lines)+'\n',expected


def run_solver():
    data,expected=queries()
    proc=subprocess.run(['z3','-in'],input=data,text=True,stdout=subprocess.PIPE,timeout=60,check=True)
    if proc.stdout.splitlines()!=[v for pair in expected.items() for v in pair]:
        raise ValueError('Solver result mismatch: '+proc.stdout)
    return proc.stdout


if __name__=='__main__':
    print(run_solver(),end='')
