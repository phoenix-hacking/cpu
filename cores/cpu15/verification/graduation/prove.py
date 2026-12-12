"""Small exact arithmetic and control projections, independent of simulation."""
from pathlib import Path
import subprocess
import re

ROOT = Path(__file__).resolve().parents[2]


def guards(path, *items):
    source = (ROOT/'rtl'/path).read_text()
    for anchor in items:
        if source.count(anchor) != 1:
            raise ValueError(f'{path}: missing or repeated {anchor}')
    return source


def token(width):
    source = guards('cpu15_replay_backend.sv',
        "LAST_GROUP_START = 64'hffff_ffff_ffff_ffff - 64'(WIDTH);",
        'assign token_stop_o = token_q > LAST_GROUP_START;',
        'can_accept=!token_stop_o&&count_d<ENTRIES&&(!destination_needed||physical>=0);',
        'if(dispatch_valid_i[lane]&&can_accept)begin', 'fresh.token=token_d;',
        'token_d=token_d+1;', 'token_d=token_q;', 'token_q<=token_d;', 'token_q<=1;',
        'integer_owner_d[physical]=token_d;', 'fp_owner_d[physical]=token_d;')
    if len(re.findall(r'\btoken_d\s*=(?!=)', source)) != 2:
        raise ValueError('changed token recurrence')
    guards('cpu15_core.sv', '.quiesce_i(quiesce_i||token_stop)',
        'assign admitted_dispatch_valid=(admission_stop_o||ra_barrier)?\'0:dispatch_valid;',
        'assign all_idle=!(|occupied_i)&&external_coherent_idle_i&&!active_q&&!core_req_valid_i&&!rsp_valid_i;',
        'if(warm_resets_o==LAST_EPOCH)begin', 'state_q<=EPOCH_LOCKED;',
        'warm_resets_o<=warm_resets_o+1;')
    # Tokens use the same 64-bit unsigned comparison as the hardware. Rank
    # counts accepted lanes only, so holes and early dispatch stops are covered.
    return f"""(set-logic QF_BV)
(define-sort Word () (_ BitVec 64))
(define-fun max () Word #xffffffffffffffff)
(define-fun zero () Word (_ bv0 64))
(define-fun width () Word (_ bv{width} 64))
(declare-const next Word)
(declare-const requests Word)
(declare-const older Word)
(declare-const i Word)
(declare-const j Word)
(declare-const epoch Word)
(assert (bvugt next zero))
(assert (bvule requests width))
(define-fun stop () Bool (bvugt next (bvsub max width)))
(define-fun accepted () Word (ite stop zero requests))
(define-fun after () Word (bvadd next accepted))
(define-fun fresh ((k Word)) Word (bvadd next k))
""", {
        'wrap': '(or (bvult after next) (= after zero))',
        'stopped-progress': '(and stop (not (= after next)))',
        'live-alias': '(and (bvult older next) (bvult i accepted) (bvuge older (fresh i)))',
        'lane-alias': '(and (bvult i j) (bvult j accepted) (bvuge (fresh i) (fresh j)))',
        'last-owner': '(and (bvult i accepted) (bvuge (fresh i) after))',
        'epoch-alias': '(and (not (= epoch max)) (bvule (bvadd epoch (_ bv1 64)) epoch))',
        'witness-full': '(and (= next (bvsub max width)) (= requests width) (= after max))',
        'witness-one-lane-too-late': '(and (= next (bvadd (bvsub max width) (_ bv1 64))) (= requests width) (= (bvadd next requests) zero))'
    }


def events():
    guards('cpu15_replay_control.sv', 'assign replay_valid_o=active_q&&tracker_replay_valid;',
           'assign busy_o=active_q||cancel_pending_q||tracker_live;',
           'assign alloc_valid=enable_i&&head_i.valid&&head_i.eligible&&!head_i.done&&')
    guards('cpu15_core.sv', 'assign ra_trigger=ra_trigger_q&&ra_active;',
           'assign ra_barrier=ra_active||ra_enter;', '.commit_ready_i(commit_ready_i&&!ra_barrier)',
           'ra_trigger_q<=ra_active&&!ra_restore&&runahead_response_o.valid&&runahead_response_o.class_id==0&&',
           'runahead_response_o.owner==ra_physical_owner_q;', 'assign ra_restore=ra_restore_valid&&empty;')
    guards('cpu15_replay_backend.sv','blocked=flush_i||!value_retirement_allow;',
           'queue_q[i].token==effective_replay_token&&effective_replay_valid)blocked=1;',
           'if(!blocked&&commit_ready_i&&count_q!=0&&queue_q[head_q].done)begin',
           'if(entry_index>=0&&writeback_enable_i&&!flush_i&&!retiring_flush&&grants<int\'(write_port_limit_i))begin')
    guards('cpu14_frontend.sv','interrupt_offer=irq_drain_q&&empty_i&&!interrupt_sent_q&&irq_pending_i;',
           'dispatch_o[0].fault=1;dispatch_o[0].interrupt_taken=1;')
    guards('standalone/cpu15_policy_service.sv', '.trap_interrupt_i(retire_i[0].interrupt_taken)',
           'redirect_valid_o=(retire_i[0].valid&&retire_i[0].trap)||(serial_retirement&&serial_result_q.serial_flush);')
    # The entry edge flushes every live slot. During active cycles all
    # dispatch lanes are gated off. The inductive step below permits any
    # surviving subset of old slots and arbitrary exits to normal mode.
    guards('cpu15_core.sv', '.flush_i(ra_enter||ra_restore)', 'assign ra_active=ra_state!=0;')
    guards('cpu15_replay_backend.sv','if(flush_i||retire_flush)begin',
           'for(int i=0;i<ENTRIES;i++)queue_d[i].valid=0;', 'count_d=0;tail_d=head_d;')
    guards('standalone/cpu15_runahead_controller.sv',
           'if (entry_valid_i && entry_ready_o) begin', 'state_q<=ENTRY;', 'state_q<=NORMAL; reason_q<=NONE;')
    # raw = matched physical response, including a reply after restore.
    variables = ('active enter restore trigger_q raw pending drain sent empty fault '
                 'irq_owner done ready live_replay branch_offer writeback reset leave survivor dispatch')
    return '(set-logic QF_UF)\n'+''.join(f'(declare-const {s} Bool)\n' for s in variables.split())+"""
(assert (=> active empty))
(assert (=> restore active))
(assert (=> live_replay (not empty)))
(define-fun next-active () Bool (and (not reset) (or enter (and active (not leave)))))
(define-fun next-live () Bool (and (not reset) (not enter) (not restore)
    (or (and (not empty) survivor) (and dispatch (not active)))))
(define-fun trig () Bool (and active trigger_q))
(define-fun latch () Bool (and active (not restore) raw))
(define-fun inject () Bool (and pending drain empty (not sent) (not active) (not enter)))
(define-fun flush () Bool (or enter restore))
(define-fun service () Bool (and ready (not active) (not flush) (not empty) done fault (not live_replay)))
(define-fun precise () Bool (and service (not irq_owner)))
(define-fun taken () Bool (and service irq_owner))
(define-fun branch () Bool (and branch_offer (not empty) writeback (not flush) (not service)))
""", {
        'active-empty-induction': '(and next-active next-live)',
        'entry-kills-all': '(and enter next-live)',
        'witness-entry': '(and enter (not empty) next-active (not next-live))',
        'registered-with-replay': '(and trig live_replay)',
        'registered-with-branch': '(and trig branch)',
        'registered-with-service': '(and trig service)',
        'registered-with-injection': '(and trig inject)',
        'interrupt-and-exception': '(and taken precise)',
        'replay-and-service': '(and live_replay service)',
        'branch-and-service': '(and branch service)',
        'interrupt-in-live-rob': '(and inject (not empty))',
        'late-rearm': '(and raw (or restore (not active)) latch)',
        'five-accepted': '(and branch live_replay precise taken trig)',
        'witness-branch-replay-pending': '(and branch live_replay pending)',
        'witness-trigger-pending': '(and trig pending)',
        'witness-late-service': '(and raw precise pending (not latch))',
        'witness-late-irq': '(and raw taken (not latch))',
        'witness-late-branch': '(and raw branch (not latch))',
        'witness-late-replay': '(and raw live_replay (not latch))',
    }


def check():
    results = {}
    for name,(head,queries) in [('width4',token(4)),('width6',token(6)),('events',events())]:
        text = head+''.join(f'(push 1)\n(assert {q})\n(check-sat)\n(pop 1)\n' for q in queries.values())
        actual = subprocess.check_output(['z3','-in'],input=text,text=True,timeout=60).splitlines()
        for label,result in zip(queries,actual,strict=True):
            expected = 'sat' if label.startswith('witness-') else 'unsat'
            if result != expected:
                raise ValueError(f'{name}/{label} got {result}, expected {expected}')
            results[name+'/'+label]=result
    return results


if __name__=='__main__':
    print(check())
