#!/usr/bin/env python3
"""Adversarial acceptance and lossless archive checks; no simulated evidence."""
import gzip
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]

def load(name,file):
    spec=importlib.util.spec_from_file_location(name,ROOT/'tools'/file)
    mod=importlib.util.module_from_spec(spec);spec.loader.exec_module(mod);return mod

runner=load('cpu14_inherited','cpu14-inherited.py')
cov=runner.cov

class InheritedContracts(unittest.TestCase):
    def test_all_original_outcomes_preserved(self):
        data,original=runner.manifest()
        self.assertEqual(len(original['runs']),751)
        self.assertEqual(len(data['runs']),2419)
        self.assertEqual(sum(runner.is_negative(r) for r in data['runs']),129)
        self.assertEqual(len(data['adapter_controls']),32)
        names=[r['name'] for r in data['runs']+data['adapter_controls']]
        self.assertEqual(len(names),len(set(names)))
        for run in data['runs']:
            self.assertEqual(run['origin_contract'],next(r for r in original['runs'] if r['name']==run['origin_name']))

    def test_smp_controls_preserve_program_and_exact_fatal_contracts(self):
        data, original = runner.manifest()
        helper = load('cpu14_smp_controls', 'cpu14-inherited-smp-controls.py')
        controls = [row for row in data['adapter_controls'] if row['campaign'] == 'smp-adapter-negative']
        self.assertEqual(controls, helper.controls(original))
        self.assertEqual(len(controls), 24)
        expected = {
            'durable-value': ('+CPU14_SMP_DURABLE_VALUE_NEGATIVE', 'CPU14_INHERITED_SMP_DURABLE_VALUE'),
            'durable-owner': ('+CPU14_SMP_DURABLE_OWNER_NEGATIVE', 'CPU14_INHERITED_SMP_DURABLE_OWNER'),
            'early-retire': ('+CPU14_SMP_EARLY_RETIRE_NEGATIVE', 'CPU14_INHERITED_SMP_EARLY_RETIRE'),
        }
        for tier in ('smp', 'soc'):
            self.assertIn(helper.ASSET, data['tiers'][tier]['assets'])
            for profile, name in enumerate(runner.PROFILES):
                for mutation, (argument, fatal) in expected.items():
                    selected = [row for row in controls if row['name'] == f'adapter-{tier}-{mutation}-negative--{name}']
                    self.assertEqual(len(selected), 1)
                    row = selected[0]
                    self.assertEqual(row['profile'], profile)
                    self.assertIsNone(row['origin_name'])
                    self.assertEqual(row['standalone_fatal'], fatal)
                    self.assertEqual(row['args'], ['+SEED=1', '+MAX_DELAY=0', '+POLICY=0', '+FUSION_OFF', '+OPCACHE_OFF', argument])
                    self.assertEqual(row['feature_mode'], {'fusion': 0, 'opcache': 0})
                    self.assertEqual(row['origin_contract']['standalone_fatal'], fatal)

    def test_original_isa_and_checker_programs_retained(self):
        data,_=runner.manifest()
        for name in ('fast','uvm','smp','soc','ablation-ftq2-pf0'):
            sources=data['tiers'][name]['sources']
            self.assertIn('cores/cpu05/tb/cpu05_ref_pkg.sv',sources)
            self.assertIn('cores/cpu14/rtl/cpu14_qualified_core.sv',sources)
        self.assertTrue(all(not s.startswith('cores/cpu14/verification/inherited/adapters/') for s in data['tiers']['frontend']['sources']))

class LosslessNativeArchive(unittest.TestCase):
    def raw(self):
        # Unknown counter types, unused fields, zero counters and CRLF all
        # survive. Functional extraction is a separate filtered view only.
        return (b'# SystemC::Coverage-3\n'
            b"C '\x01f\x02cores/check.sv\x01t\x02covergroup\x01h\x02zero' 0\n"
            b"C '\x01f\x02cores/check.sv\x01t\x02covergroup\x01h\x02hit' 17\r\n"
            b"C '\x01f\x02cores/check.sv\x01t\x02covergroup\x01Bt\x02illegal\x01h\x02forbidden' 0\n"
            b"C '\x01t\x02toggle\x01unknown\x02keep me' 4294967297\n"
            b'# native trailing metadata\n')

    def test_raw_roundtrip_and_original_parser_agree(self):
        raw=self.raw();skeleton,values=cov.factor(raw)
        self.assertEqual(cov.reconstruct(skeleton,cov.decode_counts(cov.encode_counts(values))),raw)
        with tempfile.TemporaryDirectory() as tmp:
            record=cov.save(raw,Path(tmp),'native')
            decoded,counts=cov.load(record,ROOT)
            self.assertEqual(cov.reconstruct(decoded,counts),raw)
            path=Path(tmp)/'full.dat';path.write_bytes(raw)
            fast=cov.functional_counts(cov.functional_index(decoded,{'cores/check.sv'},ROOT),counts)
            self.assertEqual(fast,runner.oracle.functional_bins(path,{'cores/check.sv'}))
            self.assertEqual(record['counter_count'],4)
            self.assertEqual(record['zero_counters'],2)

    def test_corrupted_or_truncated_archive_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            record=cov.save(self.raw(),Path(tmp),'native')
            path=Path(record['counters']);encoded=path.read_bytes()
            path.write_bytes(encoded[:-1])
            with self.assertRaises(ValueError):cov.load(record,ROOT)
            path.write_bytes(encoded+b'trailing')
            with self.assertRaises(ValueError):cov.decode_counts(path.read_bytes())

    def test_changed_raw_hash_and_illegal_bin_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            record=cov.save(self.raw(),Path(tmp),'native')
            record['raw_sha256']='0'*64
            with self.assertRaises(ValueError):cov.load(record,ROOT)
        skeleton,values=cov.factor(self.raw())
        values[2]=1
        with self.assertRaises(ValueError):cov.functional_counts(cov.functional_index(skeleton,{'cores/check.sv'},ROOT),values)

    def test_zero_or_unknown_counters_cannot_be_silently_dropped(self):
        skeleton,values=cov.factor(self.raw())
        with self.assertRaises(ValueError):cov.reconstruct(skeleton,values[:-1])
        with self.assertRaises(ValueError):cov.reconstruct(skeleton,values+[0])
        with self.assertRaises(ValueError):cov.factor(self.raw().replace(b"' 17",b"' -1"))

if __name__=='__main__':unittest.main()
