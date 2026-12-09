#!/usr/bin/env python3
"""Adversarial tests for source lowering, exact cone projection and receipts."""
import copy
import hashlib
import json
from pathlib import Path
import re
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0,str(Path(__file__).resolve().parent))
import lowering
import projection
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
