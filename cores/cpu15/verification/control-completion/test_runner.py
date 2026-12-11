#!/usr/bin/env python3
"""Reject vacuous, truncated and substituted native control-campaign logs."""
from __future__ import annotations
import importlib.util
from pathlib import Path
import unittest
SPEC=importlib.util.spec_from_file_location('control_runner',Path(__file__).with_name('run.py'))
runner=importlib.util.module_from_spec(SPEC);SPEC.loader.exec_module(runner)
def positive():
    lines=['CPU15_CTL_BEGIN seed=1 width=6'];rows=[]
    for n in range(14):
        rows.append({'case':n,'profile':n//2,'enabled':n%2,'records':30,'checks':500,'cycles':100,
            'before_predictions':n%2,'after_predictions':int(n==1),'uses':2 if n==1 else n%2,
            'trains':5*(n%2),'data_reads':3,'stores':2})
        lines.append('CPU15_CTL_CASE '+' '.join(f'{k}={v}' for k,v in rows[-1].items()))
    totals={'cases':14,'cycles':1400,'checks':7001,'records':420,'comparisons':210,'predictions':8,'uses':8,
        'trains':35,'coverage_hit':24,'coverage_defined':24}
    lines.append('CPU15_CTL_PASS '+' '.join(f'{k}={v}' for k,v in totals.items()))
    return '\n'.join(lines)
def negative():
    return '\n'.join(['CPU15_CTL_BEGIN seed=1 width=6',
        '[123] %Fatal: cores/cpu15/verification/control-completion/cpu15_control_completion_tb.sv:99: Assertion failed in TOP.cpu15_control_completion_tb.check: CPU15_CTL_CONTEXT_LOOKUP case=3 stale lookup',
        '%Error: cores/cpu15/verification/control-completion/cpu15_control_completion_tb.sv:99: Verilog $stop'])
class ParserTests(unittest.TestCase):
    def reject(self,text,neg=False):
        with self.assertRaises(ValueError):runner.outcome(text,1,neg)
    def test_valid_complete_fixture(self):self.assertEqual(runner.outcome(positive(),1)['totals']['cases'],14)
    def test_exact_negative(self):self.assertEqual(runner.outcome(negative(),1,True)['fatal_id'],'CPU15_CTL_CONTEXT_LOOKUP')
    def test_native_basename_negative(self):
        x=negative().replace('%Fatal: cores/cpu15/verification/control-completion/','%Fatal: ')
        self.assertEqual(runner.outcome(x,1,True)['checker_source'],'cores/cpu15/verification/control-completion/cpu15_control_completion_tb.sv')
    def test_seed_substitution(self):self.reject(positive().replace('seed=1','seed=42'))
    def test_duplicate_identity(self):self.reject('CPU15_CTL_BEGIN seed=1 width=6\n'+positive())
    def test_missing_case(self):self.reject('\n'.join(s for s in positive().splitlines() if not s.startswith('CPU15_CTL_CASE case=3 ')))
    def test_case_reordering(self):
        x=positive().splitlines();x[3],x[4]=x[4],x[3];self.reject('\n'.join(x))
    def test_disabled_prediction(self):self.reject(positive().replace('before_predictions=0','before_predictions=1',1))
    def test_unclosed_native_inventory(self):self.reject(positive().replace('coverage_hit=24','coverage_hit=23'))
    def test_false_retention(self):self.reject(positive().replace('after_predictions=1','after_predictions=0'))
    def test_zero_checks(self):self.reject(positive().replace('checks=500','checks=0',1))
    def test_changed_totals(self):self.reject(positive().replace('records=420','records=421'))
    def test_missing_positive_marker(self):self.reject(positive().split('CPU15_CTL_PASS')[0])
    def test_positive_plus_fatal(self):self.reject(positive()+'\n%Fatal: unrelated')
    def test_negative_plus_positive(self):self.reject(negative()+'\nCPU15_CTL_PASS cases=14',True)
    def test_wrong_checker(self):self.reject(negative().replace('CPU15_CTL_CONTEXT_LOOKUP','CPU15_CTL_ARCH_MISMATCH'),True)
    def test_wrong_checker_source(self):self.reject(negative().replace('cpu15_control_completion_tb.sv','cpu15_runahead_core.sv'),True)
    def test_unrelated_negative_error(self):self.reject(negative()+'\n%Error: another assertion',True)
    def test_completion_before_cases(self):
        x=positive().splitlines();self.reject('\n'.join([x[0],x[-1],*x[1:-1]]))
    def test_begin_after_cases(self):
        x=positive().splitlines();self.reject('\n'.join([*x[1:-1],x[0],x[-1]]))
    def test_timeout(self):self.reject(positive()+'\nCPU15_EXECUTION_TIMEOUT')
if __name__=='__main__':unittest.main()
