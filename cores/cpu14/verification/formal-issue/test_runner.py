#!/usr/bin/env python3
"""Adversarial tests for source lowering, exact cone projection and receipts."""
import copy
import ast
import contextlib
import hashlib
import gzip
import json
import io
from pathlib import Path
import re
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0,str(Path(__file__).resolve().parent))
import lowering
import projection
import invariant
import encoding
import run

FIXTURE='''(declare-sort |cpu14_formal_issue_s| 0)
(declare-fun |cpu14_formal_issue_is| (|cpu14_formal_issue_s|) Bool)
(declare-fun |cpu14_formal_issue#0| (|cpu14_formal_issue_s|) (_ BitVec 6))
(declare-fun |cpu14_formal_issue#1| (|cpu14_formal_issue_s|) (_ BitVec 32))
(define-fun |cpu14_formal_issue_n cycle| ((state |cpu14_formal_issue_s|)) (_ BitVec 6) (|cpu14_formal_issue#0| state))
(define-fun |cpu14_formal_issue_n dut.delivery.priority_q| ((state |cpu14_formal_issue_s|)) (_ BitVec 32) (|cpu14_formal_issue#1| state))
(define-fun |cpu14_formal_issue_u| ((state |cpu14_formal_issue_s|)) Bool true)
(define-fun |cpu14_formal_issue_h| ((state |cpu14_formal_issue_s|)) Bool true)
(define-fun |cpu14_formal_issue_i| ((state |cpu14_formal_issue_s|)) Bool (and (= (|cpu14_formal_issue#0| state) (_ bv0 6)) (= (|cpu14_formal_issue#1| state) (_ bv0 32))))
(define-fun |cpu14_formal_issue_t| ((state |cpu14_formal_issue_s|) (next_state |cpu14_formal_issue_s|)) Bool (and (= (bvadd (|cpu14_formal_issue#0| state) (_ bv1 6)) (|cpu14_formal_issue#0| next_state)) (= (ite (= (|cpu14_formal_issue#0| state) (_ bv0 6)) (_ bv0 32) (bvurem (bvadd (|cpu14_formal_issue#1| state) (_ bv1 32)) (_ bv6 32))) (|cpu14_formal_issue#1| next_state))))
'''

class ProjectionTests(unittest.TestCase):
    def reject(self,text):
        with self.assertRaises(ValueError):projection.project(text)
    def test_exact_equations(self):
        _,audit=projection.project(FIXTURE)
        for equation in list(audit['initial'].values())+list(audit['transition'].values()):self.assertIn(equation,FIXTURE)
    def test_two_register_closed_cone(self):
        _,audit=projection.project(FIXTURE);self.assertEqual(len(audit['registers']),2);self.assertEqual(audit['assumptions'],0)
    def test_duplicate_definition(self):self.reject(FIXTURE+FIXTURE.splitlines()[2]+'\n')
    def test_missing_cursor(self):self.reject('\n'.join(x for x in FIXTURE.splitlines() if '_n dut.delivery' not in x))
    def test_missing_cycle(self):self.reject('\n'.join(x for x in FIXTURE.splitlines() if '_n cycle' not in x))
    def test_wrong_cursor_width(self):self.reject(FIXTURE.replace('(_ BitVec 32) (|cpu14_formal_issue#1| state)','(_ BitVec 31) (|cpu14_formal_issue#1| state)'))
    def test_computed_cursor_alias(self):self.reject(FIXTURE.replace('(_ BitVec 32) (|cpu14_formal_issue#1| state)','(_ BitVec 32) (bvadd (|cpu14_formal_issue#1| state) (_ bv1 32))'))
    def test_register_alias(self):self.reject(FIXTURE.replace('(_ BitVec 32) (|cpu14_formal_issue#1| state)','(_ BitVec 32) (|cpu14_formal_issue#0| state)'))
    def test_free_input_dependency(self):
        text=FIXTURE.replace('(_ bv1 32)) (_ bv6','(|cpu14_formal_issue#2| state)) (_ bv6')
        self.reject('(declare-fun |cpu14_formal_issue#2| (|cpu14_formal_issue_s|) (_ BitVec 32))\n'+text)
    def test_undefined_dependency(self):self.reject(FIXTURE.replace('(bvadd (|cpu14_formal_issue#1| state)','(bvadd (|undefined| state)'))
    def test_missing_transition(self):self.reject(FIXTURE.replace('(|cpu14_formal_issue#1| next_state)','(|cpu14_formal_issue#9| next_state)'))
    def test_missing_initial(self):self.reject(FIXTURE.replace('(= (|cpu14_formal_issue#1| state) (_ bv0 32))','true'))
    def test_coupled_initial(self):self.reject(FIXTURE.replace('(_ bv0 32))))','(concat (_ bv0 26) (|cpu14_formal_issue#0| state)))))',1))
    def test_added_assumption(self):self.reject(FIXTURE.replace('_u| ((state |cpu14_formal_issue_s|)) Bool true','_u| ((state |cpu14_formal_issue_s|)) Bool false'))
    def test_hierarchy_constraint(self):self.reject(FIXTURE.replace('_h| ((state |cpu14_formal_issue_s|)) Bool true','_h| ((state |cpu14_formal_issue_s|)) Bool false'))
    def test_added_smt_command(self):self.reject(FIXTURE+'(assert false)\n')
    def test_unbalanced_smt(self):self.reject(FIXTURE[:-3])

class SourceAndIntervalTests(unittest.TestCase):
    def test_observer_only_selection(self):
        source='always_comb begin data=next_data; assert(data==1)else $fatal(1,"x"); end'
        text,removed=lowering.select_observers(source);self.assertEqual(text,'always_comb begin data=next_data; ; end');self.assertEqual(len(removed),1)
    def test_nested_assertion_parentheses(self):
        text,_=lowering.select_observers('assert((a&&f(b))||c);');self.assertEqual(text,';')
    def test_comments_and_strings(self):
        text,_=lowering.select_observers('// assert(0);\n$display("assert(0)"); assert(a);');self.assertIn('$display("assert(0)")',text)
    def test_observer_block_state_write_rejected(self):
        source=(run.ROOT/'cores/cpu14/rtl/cpu14_qualified_backend.sv').read_text()
        source=source.replace("live=0;used_x='0;used_f='0;","count_q<=0;live=0;used_x='0;used_f='0;")
        with self.assertRaises(ValueError):lowering.lower(source,'cpu14_qualified_backend.sv')
    def test_observer_block_exact_hash(self):
        source=(run.ROOT/'cores/cpu14/rtl/cpu14_qualified_backend.sv').read_text()
        _,audit=lowering.lower(source,'cpu14_qualified_backend.sv')
        self.assertEqual(len(audit['unselected_observer_blocks']),1)
        block=audit['unselected_observer_blocks'][0]
        self.assertEqual(hashlib.sha256(block['original'].encode()).hexdigest(),block['sha256'])
    def test_unknown_assertion_action(self):
        with self.assertRaises(ValueError):lowering.select_observers('assert(a)else data=0;')
    def test_added_rtl_assumption(self):
        with self.assertRaises(ValueError):lowering.select_observers('assume(a);')
    def test_unreviewed_allocation_inventory(self):
        with self.assertRaises(ValueError):lowering.lower('module x;endmodule','cpu14_qualified_backend.sv')
    def test_concurrent_observer(self):
        text,removed=lowering.select_observers('assert property(@(posedge clk_i) a|=>b)else $fatal(1,"held");');self.assertEqual(text,';');self.assertEqual(len(removed),1)
    def test_allocation_write_exact_guard(self):
        text,audit=lowering.lower('queue_d[tail_d]=fresh;','cpu14_qualified_backend.sv');self.assertIn('if(tail_d==formal_slot)queue_d[formal_slot]=fresh;',text);self.assertEqual(len(audit['frontend_lowerings']),1)
    def test_single_steps(self):self.assertEqual(run.checked_steps('Checking assertions in step 0..\nChecking assertions in step 1..','assertions'),[0,1])
    def test_batch_steps(self):self.assertEqual(run.checked_steps('Checking assertions in steps 0 to 3..','assertions'),[0,1,2,3])
    def test_overlap(self):
        with self.assertRaises(ValueError):run.checked_steps('Checking assertions in steps 0 to 3..\nChecking assertions in step 3..','assertions')
    def test_reversed_interval(self):
        with self.assertRaises(ValueError):run.checked_steps('Checking assertions in steps 3 to 0..','assertions')
    def test_missing_interior_step(self):
        text='Solver: z3\nStatus: PASSED\n'+''.join('Checking '+a+' in step '+str(n)+'..\n' for a in ('assumptions','assertions') for n in range(32) if n!=17)
        with self.assertRaises(ValueError):run.pass_log(text)
    def test_missing_tail(self):
        text='Solver: z3\nStatus: PASSED\n'+''.join('Checking '+a+' in steps 0 to 30..\n' for a in ('assumptions','assertions'))
        with self.assertRaises(ValueError):run.pass_log(text)
    def test_missing_presat(self):
        with self.assertRaises(ValueError):run.pass_log('Solver: z3\nStatus: PASSED\nChecking assertions in steps 0 to 31..')
    def test_duplicate_solver(self):
        with self.assertRaises(ValueError):run.pass_log('Solver: z3\nSolver: z3\nStatus: PASSED')
    def test_unknown_status(self):
        with self.assertRaises(ValueError):run.pass_log('Solver: z3\nStatus: UNKNOWN')
    def test_premature_unsat(self):
        with self.assertRaises(ValueError):run.pass_log('Solver: z3\nStatus: PREUNSAT')
    def test_constraints_full32(self):self.assertEqual(projection.constraints('assert').count('\nassert '),32)
    def test_control_interior_only(self):
        normal=projection.constraints('assert').splitlines();bad=projection.constraints('assert',True).splitlines()
        self.assertEqual([n for n,(a,b) in enumerate(zip(normal,bad)) if a!=b],[35])
    def test_assumption_exact_values(self):self.assertEqual(projection.constraints('assume').replace('assume','assert'),projection.constraints('assert'))
    def test_invalid_constraint_kind(self):
        with self.assertRaises(ValueError):projection.constraints('cover')
    def test_vcd_missing_concrete_wire(self):
        with self.assertRaises(ValueError):run.wire({'cpu14_formal_issue.cycle':None},'cycle')
    def test_vcd_noncontiguous_states(self):
        with self.assertRaises(ValueError):run.vcd_values('$var integer 32 t smt_step $end\n$enddefinitions $end\nb0 t\nb10 t\n')

class InvariantTests(unittest.TestCase):
    def test_partial_add_all_represented_values(self):
        samples=[invariant.Bits(4,m,v&m) for m,v in ((0,0),(15,0),(15,15),(12,4),(3,1),(10,2),(8,0),(8,8))]
        for left in samples:
            for right in samples:
                result=invariant.add(left,right)
                for a in range(16):
                    for b in range(16):
                        if a&left.mask==left.value and b&right.mask==right.value:
                            self.assertEqual(((a+b)&15)&result.mask,result.value)
    def test_join_preserves_only_common_known_bits(self):
        result=invariant.known(4,5).meet(invariant.known(4,7))
        self.assertEqual((result.mask,result.value),(13,5))
    def evaluator(self,value):
        model=invariant.Model.__new__(invariant.Model)
        model.defs={'|x|':['declare-fun','|x|',[invariant.SORT],['_','BitVec',str(value.width)]]}
        model.state={'|x|':value};model.cache={}
        return model
    def test_unsigned_remainder_upper_bits(self):
        value=self.evaluator(invariant.unknown(32)).evaluate(['bvurem',['|x|','state'],['_','bv6','32']])
        self.assertEqual((value.mask,value.value),(0xfffffff8,0))
    def test_signed_remainder_preserves_unknown_sign(self):
        value=self.evaluator(invariant.unknown(32)).evaluate(['bvsrem',['|x|','state'],['_','bv6','32']])
        self.assertEqual(value.mask,0)
    def test_signed_remainder_nonnegative_range(self):
        value=self.evaluator(invariant.Bits(32,1<<31,0)).evaluate(['bvsrem',['|x|','state'],['_','bv6','32']])
        self.assertEqual((value.mask,value.value),(0xfffffff8,0))
    def small_query(self,extra=''):
        return '(set-logic QF_UFBV)\n(declare-sort '+invariant.SORT+' 0)\n(declare-fun |q| ('+invariant.SORT+') (_ BitVec 4))\n(declare-fun cpu14_aux_s0 () '+invariant.SORT+')\n(declare-fun cpu14_aux_s1 () '+invariant.SORT+')\n'+extra+'\n(get-value ((|q| cpu14_aux_s0) (|q| cpu14_aux_s1) (|q| cpu14_aux_s0) (|q| cpu14_aux_s1)))\n'
    def test_alpha_expansion_caches_exact_applications(self):
        text,audit=invariant.unroll_query(self.small_query())
        self.assertEqual(len(audit['expansions']),2)
        self.assertEqual(audit['witness_expressions'][0],audit['witness_expressions'][2])
        self.assertNotIn('(declare-sort',text)
    def test_alpha_rejects_bare_state_comparison(self):
        with self.assertRaises(ValueError):invariant.unroll_query(self.small_query('(assert (= cpu14_aux_s0 cpu14_aux_s1))'))
    def test_alpha_rejects_nonstate_argument(self):
        with self.assertRaises(ValueError):invariant.unroll_query(self.small_query().replace('('+invariant.SORT+') (_ BitVec 4)','((_ BitVec 4)) (_ BitVec 4)'))
    def test_alpha_rejects_duplicate_definition(self):
        with self.assertRaises(ValueError):invariant.unroll_query(self.small_query('(declare-fun |q| ('+invariant.SORT+') (_ BitVec 4))'))
    def proof_log(self):
        labels=['INIT_NONVACUOUS','BASE','STEP_NONVACUOUS','STEP_RESET','STEP_ACTIVE','ACTIVE_NONVACUOUS','CONTROL']
        answers=['sat','unsat','sat','unsat','unsat','sat','sat']
        return ''.join('CPU14_INVARIANT_'+name+'\n'+answer+'\n' for name,answer in zip(labels,answers))+'((a true) (b false) (c #b000001) (d #x0000))\n'
    def inspect(self,text):return invariant.inspect_unrolled_log(text,{'control_symbol':'|q|'},{'witness_expressions':['a','b','c','d']})
    def test_induction_receipt_exact(self):self.assertEqual(self.inspect(self.proof_log())['actual_value'],0)
    def test_induction_rejects_missing_active_case(self):
        with self.assertRaises(ValueError):self.inspect(self.proof_log().replace('CPU14_INVARIANT_STEP_ACTIVE\nunsat\n',''))
    def test_induction_rejects_sat_step(self):
        with self.assertRaises(ValueError):self.inspect(self.proof_log().replace('CPU14_INVARIANT_STEP_ACTIVE\nunsat','CPU14_INVARIANT_STEP_ACTIVE\nsat'))
    def test_induction_rejects_false_original_conjunction(self):
        with self.assertRaises(ValueError):self.inspect(self.proof_log().replace('(a true)','(a false)'))
    def test_induction_rejects_incorrect_control_value(self):
        with self.assertRaises(ValueError):self.inspect(self.proof_log().replace('(d #x0000)','(d #x0001)'))


class EncodingTests(unittest.TestCase):
    def setUp(self):
        self.fact={'symbol':'|q|','width':8,'mask':255,'value':0,'sort':['_','BitVec','8'],'path':['\\dut','value_q']}
        self.plan={'facts':[self.fact],'control_symbol':'|q|'}
    def test_full_width_replacement(self):
        self.assertEqual(encoding.replacement(self.fact,'x'),['bvor',['bvand','x',['_','bv0','8']],['_','bv0','8']])
    def test_partial_mask_preserves_all_unknown_bits(self):
        fact={**self.fact,'mask':240,'value':160}
        for raw in range(256):
            encoded=(raw&15)|160
            self.assertEqual(encoded&15,raw&15);self.assertEqual(encoded&240,160)
            if raw&240==160:self.assertEqual(encoded,raw)
        self.assertIn('(_ bv15 8)',projection.emit(encoding.replacement(fact,'x')))
    def test_control_changes_exact_bit(self):
        self.assertEqual(encoding.replacement(self.fact,'x',True)[1][-1],['_','bv1','8'])
    def test_no_partial_boolean(self):
        with self.assertRaises(ValueError):encoding.replacement({**self.fact,'sort':'Bool','mask':0},'x')
    def proof_log(self):
        checks=list(zip(['NONVACUOUS','SURJECTIVE','RANGE','UNKNOWN_BITS','CONTROL'],['sat','unsat','unsat','unsat','sat']))
        wanted=projection.parse(encoding.query(self.plan))[-1].ast[1]
        pairs=[[expression,value] for expression,value in zip(wanted,['#x01','#x00','#x01','true','false'])]
        return ''.join('CPU14_ENCODING_'+name+'\n'+answer+'\n' for name,answer in checks)+projection.emit(pairs)+'\n'
    def test_exact_equivalence_and_control_receipt(self):self.assertTrue(encoding.inspect_log(self.proof_log(),self.plan)['correct_fact'])
    def test_missing_surjectivity_rejected(self):
        with self.assertRaises(ValueError):encoding.inspect_log(self.proof_log().replace('CPU14_ENCODING_SURJECTIVE\nunsat\n',''),self.plan)
    def test_nonvacuity_unsat_rejected(self):
        with self.assertRaises(ValueError):encoding.inspect_log(self.proof_log().replace('CPU14_ENCODING_NONVACUOUS\nsat','CPU14_ENCODING_NONVACUOUS\nunsat'),self.plan)
    def test_bad_mask_actual_value_rejected(self):
        with self.assertRaises(ValueError):encoding.inspect_log(self.proof_log().replace('#x01','#x00'),self.plan)
    def test_concrete_width_checked(self):
        with self.assertRaises(ValueError):encoding.concrete('#b0',['_','BitVec','8'])
    def test_concrete_boolean_type_checked(self):
        with self.assertRaises(ValueError):encoding.concrete('#b1','Bool')
    def test_unknown_capture_bits_rejected(self):
        with self.assertRaises((ValueError,TypeError)):encoding.concrete('#bxx',['_','BitVec','2'])
    def test_added_source_command_rejected(self):
        with self.assertRaises(ValueError):encoding.definitions(FIXTURE+'(assert false)')
    def test_extra_source_sort_rejected(self):
        with self.assertRaises(ValueError):encoding.definitions(FIXTURE+'(declare-sort |other| 0)')
    def test_duplicate_source_rejected(self):
        with self.assertRaises(ValueError):encoding.definitions(FIXTURE+FIXTURE.splitlines()[2])
    def test_nonstate_source_function_rejected(self):
        with self.assertRaises(ValueError):encoding.definitions(FIXTURE+'(declare-fun |extra| ((_ BitVec 1)) Bool)')
    def test_unpinned_control_flow_rejected(self):
        with self.assertRaises(ValueError):encoding.instrument('def write_trace(a,b,c): pass')
    def test_parser_normalizes_only_whitespace_atoms(self):
        self.assertEqual(encoding.parsed_ast(['and',['=','x','y',''],'']),['and',['=','x','y']])
        self.assertEqual(encoding.parsed_ast(['""']),['""'])
    def cover_helper(self,index=0,mask='#b01'):
        names=['|cpu14_formal_issue_c 0|','|cpu14_formal_issue_c 1|']
        body=['concat']+[['ite',[n,'state'],'#b1','#b0'] for n in names] if index==0 else ['bvand',['covers_'+str(index-1),'state'],mask]
        return ['define-fun','covers_'+str(index),[['state',invariant.SORT]],['_','BitVec','2'],body],{'cover_symbols':names}
    def test_exact_pinned_cover_helpers(self):
        first,plan=self.cover_helper();second,_=self.cover_helper(1)
        self.assertEqual(encoding.accept_cover_helper(first,plan,[]),first)
        self.assertEqual(encoding.accept_cover_helper(second,plan,[first]),second)
    def test_cover_helper_cannot_change_goal(self):
        first,plan=self.cover_helper();first[4][1][1][0]='|different|'
        with self.assertRaises(ValueError):encoding.accept_cover_helper(first,plan,[])
    def test_cover_helper_cannot_reopen_goal(self):
        first,plan=self.cover_helper();second,_=self.cover_helper(1);third,_=self.cover_helper(2,'#b11')
        with self.assertRaises(ValueError):encoding.accept_cover_helper(third,plan,[first,second])
    def test_cover_helper_must_remove_a_goal(self):
        first,plan=self.cover_helper();second,_=self.cover_helper(1,'#b11')
        with self.assertRaises(ValueError):encoding.accept_cover_helper(second,plan,[first])
    def expansion_fixture(self):
        source='(declare-sort '+invariant.SORT+' 0)\n(declare-fun |q| ('+invariant.SORT+') (_ BitVec 8))\n(define-fun |f| ((state '+invariant.SORT+')) Bool (= (|q| state) (_ bv0 8)))\n'
        defs=encoding.definitions(source,[self.fact]);plan={**self.plan,'source_ast_hashes':{k:encoding.digest(projection.emit(v)) for k,v in defs.items()}}
        rows=[{'generated':'|UNROLL#0|','source_symbol':'|q|','objects':['s0'],
               'statements':['(declare-fun |UNROLL#0| () (_ BitVec 8))']},
              {'generated':'|UNROLL#1|','source_symbol':'|q|','objects':['s1'],'raw':'|CPU14 RAW#0|',
               'statements':['(declare-fun |CPU14 RAW#0| () (_ BitVec 8))',projection.emit(['define-fun','|UNROLL#1|',[],self.fact['sort'],encoding.replacement(self.fact,'|CPU14 RAW#0|')])]},
              {'generated':'|UNROLL#2|','source_symbol':'|f|','objects':['s1'],
               'statements':['(define-fun |UNROLL#2| () Bool (= |UNROLL#1| (_ bv0 8)))']}]
        return source,plan,rows
    def check_expansions(self,mutate=None,stream_mutate=None):
        source,plan,rows=self.expansion_fixture()
        if mutate:mutate(rows)
        statements=''.join(s+'\n' for row in rows for s in row['statements'])
        stream='(set-logic QF_BV)\n'+statements
        if stream_mutate:stream=stream_mutate(stream)
        meta={'expansions':len(rows),'encoded_accessors':1,'encoding_by_state':{'s1':1},
              'generated_statements_sha256':encoding.digest(statements),'solver_input_sha256':encoding.digest(stream),'solver_input_bytes':len(stream)}
        with tempfile.TemporaryDirectory() as temporary:
            audit=Path(temporary)/'audit.gz';actual=Path(temporary)/'input.gz'
            identities=[{k:v for k,v in r.items() if k!='statements'} for r in rows]
            audit.write_bytes(gzip.compress(''.join(encoding.jsontext(r)+'\n' for r in identities).encode(),mtime=0));actual.write_bytes(gzip.compress(stream.encode(),mtime=0))
            return encoding.validate_expansions(plan,source,audit,actual,meta)
    def test_exact_source_congruence(self):self.assertEqual(self.check_expansions()['expansions'],3)
    def test_changed_source_operator_rejected(self):
        with self.assertRaises(ValueError):self.check_expansions(lambda r:r[2]['statements'].__setitem__(0,r[2]['statements'][0].replace('(= ','(distinct ')))
    def test_cross_state_alias_rejected(self):
        with self.assertRaises(ValueError):self.check_expansions(lambda r:r[2]['statements'].__setitem__(0,r[2]['statements'][0].replace('|UNROLL#1|','|UNROLL#0|')))
    def test_unproved_unknown_bit_fix_rejected(self):
        with self.assertRaises(ValueError):self.check_expansions(lambda r:r[1]['statements'].__setitem__(1,r[1]['statements'][1].replace('(_ bv0 8)','(_ bv1 8)',1)))
    def test_original_state0_encoding_rejected(self):
        with self.assertRaises(ValueError):self.check_expansions(lambda r:r[1].update(objects=['s0']))
    def test_missing_actual_solver_definition_rejected(self):
        with self.assertRaises(ValueError):self.check_expansions(stream_mutate=lambda s:s.replace('(declare-fun |UNROLL#0| () (_ BitVec 8))\n',''))
    def test_extra_actual_solver_definition_rejected(self):
        with self.assertRaises(ValueError):self.check_expansions(stream_mutate=lambda s:s+'(declare-fun |UNROLL#99| () Bool)\n')
    def test_same_field_state_multiple_variables_rejected(self):
        def duplicate(rows):
            rows.append({'generated':'|UNROLL#3|','source_symbol':'|q|','objects':['s0'],
                         'statements':['(declare-fun |UNROLL#3| () (_ BitVec 8))']})
        with self.assertRaises(ValueError):self.check_expansions(duplicate)
    def lift_fixture(self):
        predicate='|cpu14_formal_issue_c 0|'
        source=FIXTURE+'(define-fun '+predicate+' ((state '+invariant.SORT+')) Bool (= (|cpu14_formal_issue#0| state) (_ bv1 6)))\n'
        defs=encoding.definitions(source)
        plan={'model_sha256':encoding.digest(source),'declarations':{n:x[3] for n,x in defs.items() if x[0]=='declare-fun'},'predicates':{predicate:'Bool'}}
        states=[]
        for step in range(2):
            values={'|cpu14_formal_issue_is|':'true' if step==0 else 'false','|cpu14_formal_issue#0|':encoding.bv(step,6),'|cpu14_formal_issue#1|':encoding.bv(0,32)}
            states.append({'step':step,'values':values,'properties':{predicate:'true' if step else 'false'}})
        capture={'schema_version':1,**plan,'states':states};targets=[{'step':1,'symbol':predicate,'value':True}]
        return source,plan,capture,targets
    def test_original_lift_keeps_full_transition_operators(self):
        text,audit=encoding.lift_query(*self.lift_fixture())
        self.assertIn('bvurem',text);self.assertIn('bvadd',text)
        self.assertNotIn('cpu14_proved_register_invariant',text)
        self.assertEqual(audit['states'],2);self.assertEqual(audit['state_fields'],3)
    def test_capture_missing_original_field_rejected(self):
        source,plan,capture,targets=self.lift_fixture();capture['states'][0]['values'].pop('|cpu14_formal_issue#1|')
        with self.assertRaises(ValueError):encoding.lift_query(source,plan,capture,targets)
    def test_capture_missing_property_rejected(self):
        source,plan,capture,targets=self.lift_fixture();capture['states'][1]['properties'].clear()
        with self.assertRaises(ValueError):encoding.lift_query(source,plan,capture,targets)
    def test_capture_skipped_original_state_rejected(self):
        source,plan,capture,targets=self.lift_fixture();capture['states'][1]['step']=2
        with self.assertRaises(ValueError):encoding.lift_query(source,plan,capture,targets)
    def test_lift_false_original_target_rejected(self):
        source,plan,capture,targets=self.lift_fixture();targets[0]['step']=0
        with self.assertRaises(ValueError):encoding.lift_query(source,plan,capture,targets)
    def test_lift_no_target_rejected(self):
        source,plan,capture,_=self.lift_fixture()
        with self.assertRaises(ValueError):encoding.lift_query(source,plan,capture,[])
    def test_lift_solver_unknown_rejected(self):
        query,_=encoding.lift_query(*self.lift_fixture())
        with self.assertRaises(ValueError):encoding.inspect_lift('CPU14_ORIGINAL_TRACE_LIFT\nunknown\n',query)


class BatchCaptureTests(unittest.TestCase):
    def capture(self,mutation=None,new_declaration=False):
        plan={'model_sha256':'0'*64,'declarations':{'|r|':['_','BitVec','8']},'predicates':{'|p|':'Bool'}}
        class Solver:
            unroll_idcnt=12
            def __init__(self):self.writes=[];self.reads=0;self.aliases={}
            def parse(self,text):return projection.parse(text)[0].ast
            def unroll_stmt(self,node):
                if new_declaration:self.unroll_idcnt+=1
                key=tuple(node)
                if key not in self.aliases:self.aliases[key]='|v'+str(len(self.aliases))+'|'
                return self.aliases[key]
            def write(self,text):self.writes.append(text)
            def read(self):
                self.reads+=1
                pairs=[[name,'#x01' if key[0]=='|r|' else 'true'] for key,name in self.aliases.items()]
                if mutation:mutation(pairs)
                return projection.emit(pairs)
        solver=Solver();tree=ast.parse((run.HERE/'bridge.py').read_text())
        functions=[node for node in ast.walk(tree) if isinstance(node,ast.FunctionDef) and node.name=='capture']
        self.assertEqual(len(functions),1)
        module=ast.fix_missing_locations(ast.Module(body=functions,type_ignores=[]))
        with tempfile.TemporaryDirectory() as directory:
            namespace={'plan':plan,'encoding':encoding,'Path':Path,'json':json,'traces':[]}
            exec(compile(module,'<actual bridge capture>','exec'),namespace,namespace)
            with contextlib.redirect_stdout(io.StringIO()):
                namespace['capture']({'smt':solver,'vcdfile':str(Path(directory)/'trace-%.vcd')},0,3,'0')
            result=json.loads((Path(directory)/'trace-0.states.json').read_text())
        return solver,result
    def test_single_read_contains_every_frame_and_field(self):
        solver,result=self.capture()
        self.assertEqual(solver.reads,1);self.assertEqual(len(solver.writes),1)
        self.assertEqual([x['step'] for x in result['states']],[0,1,2])
        self.assertEqual(len(projection.parse(solver.writes[0])[0].ast[1]),6)
    def test_reordered_solver_values_rejected(self):
        with self.assertRaises(ValueError):self.capture(lambda pairs:pairs.reverse())
    def test_missing_solver_value_rejected(self):
        with self.assertRaises(ValueError):self.capture(lambda pairs:pairs.pop())
    def test_wrong_width_solver_value_rejected(self):
        with self.assertRaises(ValueError):self.capture(lambda pairs:pairs[0].__setitem__(1,'#b1'))
    def test_new_model_declaration_rejected(self):
        with self.assertRaises(ValueError):self.capture(new_declaration=True)


class ReceiptTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.case=run.manifest()['cases'][0]
        path=run.BUILD/cls.case['name']/'result.json'
        if not path.exists():
            if not run.REPORT.exists():raise unittest.SkipTest('execute canonical suite before receipt mutations')
            report=json.loads(run.REPORT.read_text());meta=report['execution_archive']
            archive=run.ROOT/meta['path']
            if hashlib.sha256(archive.read_bytes()).hexdigest()!=meta['sha256']:raise ValueError('test archive changed')
            temporary=tempfile.TemporaryDirectory(prefix='cpu14-receipt-tests-');root=Path(temporary.name)
            old_root,old_build,old_here=run.ROOT,run.BUILD,run.HERE
            for name,digest in report['source_hashes'].items():
                data=(old_root/name).read_bytes()
                if hashlib.sha256(data).hexdigest()!=digest:raise ValueError('test source changed')
                target=root/name;target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(data)
            with zipfile.ZipFile(archive) as saved:
                if len(saved.namelist())!=len(set(saved.namelist())) or set(saved.namelist())!=set(meta['members']):raise ValueError('test archive inventory changed')
                for name in saved.namelist():
                    if not name.startswith('build/cpu14/formal-issue/') or '..' in Path(name).parts:raise ValueError('unsafe test archive path')
                    data=saved.read(name)
                    if meta['members'][name]!={'sha256':hashlib.sha256(data).hexdigest(),'bytes':len(data)}:raise ValueError('test archive member changed')
                    target=root/name;target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(data)
            run.ROOT=root;run.BUILD=root/'build/cpu14/formal-issue';run.HERE=root/old_here.relative_to(old_root)
            def restore():
                run.ROOT=old_root;run.BUILD=old_build;run.HERE=old_here;temporary.cleanup()
            cls.addClassCleanup(restore)
            path=run.BUILD/cls.case['name']/'result.json'
        cls.record=json.loads(path.read_text());cls.current=cls.record['inputs']
    def reject(self,change):
        row=copy.deepcopy(self.record);change(row)
        with self.assertRaises((ValueError,KeyError,OSError)):run.inspect(row,self.current)
    def test_positive_receipt(self):run.inspect(self.record,self.current)
    def test_status(self):self.reject(lambda r:r.update(status='pending'))
    def test_input_bound(self):self.reject(lambda r:r['inputs']['case'].update(bound=31))
    def test_source_hash(self):self.reject(lambda r:r['inputs']['source_hashes'].update({next(iter(r['inputs']['source_hashes'])):'0'*64}))
    def test_tool_hash(self):self.reject(lambda r:r['inputs']['tools']['files'].update({next(iter(r['inputs']['tools']['files'])):'0'*64}))
    def test_model_hash(self):self.reject(lambda r:r['model'].update(sha256='0'*64))
    def test_model_path(self):self.reject(lambda r:r['model'].update(path='build/cpu14/formal-issue/wrong.smt2'))
    def test_model_size(self):self.reject(lambda r:r['model'].update(bytes=1))
    def test_property_missing(self):self.reject(lambda r:r['properties']['assertions'].pop('formal_issue_unique'))
    def test_property_location(self):self.reject(lambda r:r['properties']['assertions']['formal_issue_unique'].update(source='wrong:1.1'))
    def test_cover_inventory(self):self.reject(lambda r:r['properties']['covers'].pop())
    def test_lowering_inventory(self):self.reject(lambda r:r['lowered_rtl'].clear())
    def test_projection_values(self):self.reject(lambda r:r['projection']['values'].__setitem__(17,0))
    def test_projection_assumptions(self):self.reject(lambda r:r['projection']['ast'].update(assumptions=1))
    def test_projection_negative_state(self):self.reject(lambda r:r['projection'].update(negative_state=16))
    def test_cursor_log_hash(self):self.reject(lambda r:r['cursor'].update(log_sha256='0'*64))
    def test_cursor_exit(self):self.reject(lambda r:r['cursor'].update(exit_code=1))
    def test_cursor_negative_exit(self):self.reject(lambda r:r['cursor_negative'].update(exit_code=0))
    def test_cursor_witness(self):self.reject(lambda r:r['cursor_witness'].update(sha256='0'*64))
    def test_safety_exit(self):self.reject(lambda r:r['safety'].update(exit_code=1))
    def test_safety_log_hash(self):self.reject(lambda r:r['safety'].update(log_sha256='0'*64))
    def test_command_bound(self):self.reject(lambda r:r['safety']['command'].__setitem__(r['safety']['command'].index('0:4:32'),'0:4:28'))
    def test_command_no_presat(self):self.reject(lambda r:r['safety']['command'].remove('--presat'))

if __name__=='__main__':unittest.main()
