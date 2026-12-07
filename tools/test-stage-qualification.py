#!/usr/bin/env python3
"""Adversarial tests for finite-domain and executed-witness qualification."""
import copy
import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch

path=Path(__file__).with_name('stage-qualification.py')
spec=importlib.util.spec_from_file_location('qualification',path)
q=importlib.util.module_from_spec(spec)
spec.loader.exec_module(q)


def group():
    return {'name':'owners','runs':['matrix-seed-1','matrix-seed-42'],
            'axes':{'mode':['0','1'],'age':['old','new']},
            'cells':['mode=0,age=old','mode=0,age=new','mode=1,age=old','mode=1,age=new'],
            'description':'Independent accepted-owner ledger under both modes.',
            'witness_source':'cores/cpu11/tb/cpu11_lsq_tb.sv'}


class Domains(unittest.TestCase):
    def test_cartesian_complete(self):
        self.assertEqual(q.group_cells(group()),group()['cells'])
    def test_missing_cell(self):
        g=group();g['cells'].pop()
        with self.assertRaises(q.EvidenceError):q.group_cells(g)
    def test_extra_cell(self):
        g=group();g['cells'].append('mode=2,age=new')
        with self.assertRaises(q.EvidenceError):q.group_cells(g)
    def test_duplicate_cell(self):
        g=group();g['cells'].append(g['cells'][0])
        with self.assertRaises(q.EvidenceError):q.group_cells(g)
    def test_duplicate_axis(self):
        g=group();g['axes']['mode'].append('0')
        with self.assertRaises(q.EvidenceError):q.group_cells(g)
    def test_empty_axis(self):
        g=group();g['axes']['age']=[]
        with self.assertRaises(q.EvidenceError):q.group_cells(g)
    def test_nonstring_axis(self):
        g=group();g['axes']['mode']=[0,1]
        with self.assertRaises(q.EvidenceError):q.group_cells(g)
    def test_axis_delimiter_injection(self):
        g=group();g['axes']['age']=['old,mode=2','new']
        with self.assertRaises(q.EvidenceError):q.group_cells(g)
    def test_documented_exclusion(self):
        g=group();cell=g['cells'].pop();g['exclusions']=[{'cell':cell,'reason':'This fixture excludes the unreachable old-owner combination.'}]
        self.assertEqual(len(q.group_cells(g)),3)
    def test_unexplained_exclusion(self):
        g=group();cell=g['cells'].pop();g['exclusions']=[{'cell':cell,'reason':'skip'}]
        with self.assertRaises(q.EvidenceError):q.group_cells(g)
    def test_invalid_exclusion(self):
        g=group();g['exclusions']=[{'cell':'mode=9,age=old','reason':'Not part of any actual declared resource configuration.'}]
        with self.assertRaises(q.EvidenceError):q.group_cells(g)
    def test_no_runs(self):
        g=group();g['runs']=[]
        with self.assertRaises(q.EvidenceError):q.group_cells(g)
    def test_duplicate_runs(self):
        g=group();g['runs'].append(g['runs'][0])
        with self.assertRaises(q.EvidenceError):q.group_cells(g)
    def test_no_witness_source(self):
        g=group();g.pop('witness_source')
        with self.assertRaises(q.EvidenceError):q.group_cells(g)


class Witnesses(unittest.TestCase):
    line='CPU11_MATRIX id=CPU11-V003 group=owners cell=mode=0,age=old checks=3'
    def test_parse(self):
        self.assertEqual(q.parse_witnesses(self.line,11),{('CPU11-V003','owners'):{'mode=0,age=old':3}})
    def test_zero_is_not_hit(self):
        with self.assertRaises(q.EvidenceError):q.parse_witnesses(self.line.replace('checks=3','checks=0'),11)
    def test_duplicate_witness(self):
        with self.assertRaises(q.EvidenceError):q.parse_witnesses(self.line+'\n'+self.line,11)
    def test_wrong_cpu(self):
        with self.assertRaises(q.EvidenceError):q.parse_witnesses(self.line,12)
    def test_wrong_requirement_cpu(self):
        with self.assertRaises(q.EvidenceError):q.parse_witnesses(self.line.replace('id=CPU11','id=CPU12'),11)
    def test_missing_field(self):
        with self.assertRaises(q.EvidenceError):q.parse_witnesses(self.line.replace(' group=owners',''),11)
    def test_extra_field(self):
        with self.assertRaises(q.EvidenceError):q.parse_witnesses(self.line+' arbitrary=1',11)
    def test_negative_count(self):
        with self.assertRaises(q.EvidenceError):q.parse_witnesses(self.line.replace('checks=3','checks=-3'),11)
    def test_no_cross_seed_union(self):
        required=group()['cells']
        for half in (required[:2],required[2:]):
            with self.assertRaises(q.EvidenceError):q.exact_group(dict.fromkeys(half,1),required)
    def test_exact_complete(self):
        q.exact_group(dict.fromkeys(group()['cells'],1),group()['cells'])
    def test_extra_witness(self):
        with self.assertRaises(q.EvidenceError):q.exact_group({'extra':1},['required'])
    def test_unobserved_cell(self):
        with self.assertRaises(q.EvidenceError):q.exact_group({'required':0},['required'])
    def test_bool_is_not_count(self):
        with self.assertRaises(q.EvidenceError):q.exact_group({'required':True},['required'])


class OriginalCampaign(unittest.TestCase):
    def setUp(self):
        self.old = {'schema_version': 1, 'cpu': 11,
                    'tiers': {'fast': {'top': 'actual_core', 'minimum': {'events': 10}, 'exact': {'tests': 75}}},
                    'runs': [{'name': 'fast-seed-1', 'tier': 'fast', 'args': ['+SEED=1']}]}
        self.current = copy.deepcopy(self.old)

    def check(self):
        with patch.object(q, 'load', return_value=self.old):q.baseline(11, self.current)

    def test_original_contract_passes(self):self.check()
    def test_positive_cannot_become_expected_failure(self):
        self.current['runs'][0]['standalone_fatal'] = 'EXPECTED_BUT_NOT_ORIGINAL'
        with self.assertRaises(q.EvidenceError):self.check()
    def test_new_run_minimum_cannot_override_inherited_gate(self):
        self.current['runs'][0]['minimum'] = {'events': 0}
        with self.assertRaises(q.EvidenceError):self.check()
    def test_new_run_exact_cannot_override_inherited_gate(self):
        self.current['runs'][0]['exact'] = {'tests': 1}
        with self.assertRaises(q.EvidenceError):self.check()
    def test_stronger_run_gate_is_allowed(self):
        self.current['runs'][0]['minimum'] = {'events': 11, 'new_checks': 5}
        self.current['runs'][0]['exact'] = {'tests': 75, 'new_flag': 1}
        self.check()
    def test_original_negative_identity_is_preserved(self):
        self.old['runs'][0]['standalone_fatal'] = 'SPECIFIC_CHECKER'
        self.current['runs'][0]['standalone_fatal'] = 'WATCHDOG'
        with self.assertRaises(q.EvidenceError):self.check()


if __name__=='__main__':unittest.main()
