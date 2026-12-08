#!/usr/bin/env python3
"""Adversarial tests for formal evidence acceptance and the pinned solver.

The evidence tests consume an actual completed case; they do not synthesize a
passing hardware-proof record. Mutations are in-memory and never alter products.
"""
from copy import deepcopy
import json
from pathlib import Path
import subprocess
import unittest

import run


class SolverProtocol(unittest.TestCase):
    def test_incremental_queries_model_and_exit(self):
        process=subprocess.Popen([str(run.ROOT/'.tools/formal/bin/z3'),'-in','-smt2'],
            stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,
            text=True,env=run.environment())
        process.stdin.write('''(set-option :produce-models true)
(set-logic QF_BV)
(declare-fun a () (_ BitVec 8))
(assert (= a #x02))
(check-sat)
(push 1)
(assert (= a #x03))
(check-sat)
(pop 1)
(check-sat)
(get-value (a))
(exit)
''')
        process.stdin.flush()
        # An exit command must finish without waiting for the caller to close stdin.
        try:
            process.wait(timeout=10)
            self.assertEqual(process.returncode,0,process.stderr.read())
            self.assertEqual(process.stdout.read().splitlines(),
                             ['sat','unsat','sat','((a #x02))'])
        finally:
            if process.poll() is None:process.kill();process.wait()
            process.stdin.close();process.stdout.close();process.stderr.close()

    def test_nested_concat_extract_arithmetic(self):
        observed=subprocess.check_output([str(run.ROOT/'.tools/formal/bin/z3'),'-smt2',
            str(run.HERE/'counter_concat_regression.smt2')],env=run.environment(),text=True).strip()
        self.assertEqual(observed,'unsat')


class EvidenceAcceptance(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cases=json.loads((run.HERE/'cases.json').read_text())['cases']
        cls.case=cases[0]
        product=run.BUILD/cls.case['name']/'result.json'
        if not product.exists():
            raise RuntimeError('Run the actual formal completion-one case before evidence tests')
        cls.record=json.loads(product.read_text())
        cls.current=run.inputs(cls.case,run.tool_identity(run.environment()))
        run.inspect_result(cls.record,cls.current)

    def rejected(self,mutate):
        record=deepcopy(self.record)
        mutate(record)
        with self.assertRaises((ValueError,KeyError,OSError)):
            run.inspect_result(record,self.current)

    def test_actual_products_accepted(self):
        run.inspect_result(self.record,self.current)

    def test_multi_parameter_receipt_key_sorting(self):
        # Executed commands remain exact, even though the receipt serializer
        # reorders KILL_KIND and OUTPUTS relative to the declared manifest.
        original=deepcopy(self.case)
        self.assertGreaterEqual(len(original['parameters']),2)
        original['parameters']=dict(reversed(list(sorted(original['parameters'].items()))))
        restored=json.loads(json.dumps(original,sort_keys=True))
        self.assertNotEqual(list(original['parameters']),list(restored['parameters']))
        out=run.BUILD/original['name']
        sources,_=run.lowering(original,out,False)
        first=run.commands(original,out,sources);second=run.commands(restored,out,sources)
        self.assertEqual(first,second)
        self.assertIn('-G KILL_KIND=0 -G OUTPUTS=1',first['elaborate'][-1])

    def test_pending_result_rejected(self):
        self.rejected(lambda r:r.update(status='pending'))

    def test_stale_source_rejected(self):
        def mutate(record):
            hashes=record['inputs']['source_hashes']
            hashes[next(iter(hashes))]='0'*64
        self.rejected(mutate)

    def test_bound_substitution_rejected(self):
        self.rejected(lambda r:r['inputs']['case'].update(bound=self.case['bound']-1))

    def test_solver_substitution_rejected(self):
        def mutate(record):
            command=record['safety']['command']
            command[command.index('-s')+1]='yices'
        self.rejected(mutate)

    def test_logic_substitution_rejected(self):
        def mutate(record):
            command=record['safety']['command']
            command[command.index('--logic')+1]='QF_ABV'
        self.rejected(mutate)

    def test_changed_log_rejected(self):
        self.rejected(lambda r:r['safety'].update(log_sha256='0'*64))

    def test_cover_log_cannot_be_a_safety_proof(self):
        self.rejected(lambda r:r.update(safety=deepcopy(r['cover'])))

    def test_safety_log_cannot_be_a_cover_proof(self):
        self.rejected(lambda r:r.update(cover=deepcopy(r['safety'])))

    def test_witnesses_required(self):
        self.rejected(lambda r:r.update(witnesses=[]))

    def test_witness_content_bound(self):
        self.rejected(lambda r:r['witnesses'][0].update(sha256='0'*64))

    def test_smt_content_bound(self):
        self.rejected(lambda r:r['smt'].update(sha256='0'*64))

    def test_assertion_lowering_bound(self):
        self.rejected(lambda r:r.update(lowered_rtl={'unexpected':{}}))

    def test_unknown_temporal_syntax_rejected(self):
        with self.assertRaises(ValueError):
            run.lower_concurrent_assertions(
                'assert property(@(posedge clk_i) disable iff(!rst_ni) a |-> b);',1)

    def test_missing_concurrent_assertion_rejected(self):
        with self.assertRaises(ValueError):
            run.lower_concurrent_assertions('',1)


class NegativeAcceptance(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.case=json.loads((run.HERE/'cases.json').read_text())['negatives'][0]
        cls.record=json.loads((run.BUILD/cls.case['name']/'result.json').read_text())
        cls.current=run.inputs(cls.case,run.tool_identity(run.environment()))
        run.inspect_negative(cls.record,cls.current)

    def rejected(self,mutate):
        record=deepcopy(self.record);mutate(record)
        with self.assertRaises((ValueError,KeyError,OSError)):
            run.inspect_negative(record,self.current)

    def test_actual_negative_accepted(self):
        run.inspect_negative(self.record,self.current)

    def test_positive_result_cannot_be_checker_detection(self):
        self.rejected(lambda r:r.update(status='pass'))

    def test_crashed_solver_cannot_be_checker_detection(self):
        self.rejected(lambda r:r['negative'].update(exit_code=-9))

    def test_zero_exit_cannot_be_checker_detection(self):
        self.rejected(lambda r:r['negative'].update(exit_code=0))

    def test_changed_negative_log_rejected(self):
        self.rejected(lambda r:r['negative'].update(log_sha256='0'*64))

    def test_counterexample_required(self):
        self.rejected(lambda r:r.update(witness={}))

    def test_counterexample_hash_bound(self):
        self.rejected(lambda r:r['witness'].update(sha256='0'*64))

    def test_exact_failure_label_bound(self):
        self.rejected(lambda r:r['inputs']['case'].update(failure_label='unrelated_assertion'))

    def test_negative_model_hash_bound(self):
        self.rejected(lambda r:r['smt'].update(sha256='0'*64))


if __name__=='__main__':unittest.main(verbosity=2)
