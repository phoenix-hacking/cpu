#!/usr/bin/env python3
"""Adversarial release checks: stored summaries cannot replace raw evidence."""
import copy
import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('finish_stage_test', Path(__file__).with_name('finish-stage.py'))
f = importlib.util.module_from_spec(spec)
spec.loader.exec_module(f)


def bins():
    return {'ordinary': {'defined': 2, 'hit': 2, 'unhit': [], 'counts': {'a': 2, 'b': 1}},
            'ignore': {'defined': 0, 'hit': 0, 'unhit': [], 'counts': {}},
            'illegal': {'defined': 1, 'hit': 0, 'unhit': ['bad'], 'counts': {'bad': 0}}}


class CampaignInventory(unittest.TestCase):
    rows = [{'name': 'positive'}, {'name': 'negative'}]

    def test_exact_inventory(self):
        f.exact_inventory(self.rows, self.rows)

    def test_omitted_run(self):
        with self.assertRaises(f.EvidenceError): f.exact_inventory(self.rows[:1], self.rows)

    def test_added_run(self):
        with self.assertRaises(f.EvidenceError): f.exact_inventory(self.rows + [{'name': 'extra'}], self.rows)

    def test_duplicated_run(self):
        with self.assertRaises(f.EvidenceError): f.exact_inventory([self.rows[0]] * 2, self.rows)

    def test_reordered_summary(self):
        with self.assertRaises(f.EvidenceError): f.exact_inventory(list(reversed(self.rows)), self.rows)


class RawCoverage(unittest.TestCase):
    def test_original_cpu11_coverage_source_required(self):
        with self.assertRaises(f.EvidenceError):
            f.required_coverage_sources(11, {'coverage_sources': []})

    def test_cpu12_frontend_coverage_cannot_be_filtered_out(self):
        with self.assertRaises(f.EvidenceError):
            f.required_coverage_sources(12, {'coverage_sources': ['cores/cpu11/verification/uvm/cpu11_uvm_pkg.sv']})

    def test_cpu12_inherited_coverage_cannot_be_filtered_out(self):
        with self.assertRaises(f.EvidenceError):
            f.required_coverage_sources(12, {'coverage_sources': ['cores/cpu12/verification/uvm/cpu12_uvm_pkg.sv']})

    def test_additional_coverage_sources_are_permitted(self):
        f.required_coverage_sources(12, {'coverage_sources': ['cores/cpu11/verification/uvm/cpu11_uvm_pkg.sv',
            'cores/cpu12/verification/uvm/cpu12_uvm_pkg.sv', 'additional.sv']})

    def test_closed_raw_bins(self):
        f.exact_bins(bins(), bins())

    def test_fabricated_hit(self):
        raw = bins(); raw['ordinary'].update(hit=1, unhit=['b']); raw['ordinary']['counts']['b'] = 0
        with self.assertRaises(f.EvidenceError): f.exact_bins(bins(), raw)

    def test_honestly_reported_open_bin_still_blocks(self):
        raw = bins(); raw['ordinary'].update(hit=1, unhit=['b']); raw['ordinary']['counts']['b'] = 0
        with self.assertRaises(f.EvidenceError): f.exact_bins(raw, raw)

    def test_illegal_hit(self):
        raw = bins(); raw['illegal'].update(hit=1, unhit=[]); raw['illegal']['counts']['bad'] = 1
        with self.assertRaises(f.EvidenceError): f.exact_bins(raw, raw)

    def test_changed_counter(self):
        raw = bins(); raw['ordinary']['counts']['a'] += 1
        with self.assertRaises(f.EvidenceError): f.exact_bins(bins(), raw)

    def test_empty_ordinary_bins(self):
        raw = bins(); raw['ordinary'] = {'defined': 0, 'hit': 0, 'unhit': [], 'counts': {}}
        with self.assertRaises(f.EvidenceError): f.exact_bins(raw, raw)


class ExplicitInteractions(unittest.TestCase):
    def test_original_matrix_interaction(self):
        r = {'interaction': 'Policy × unknown stores', 'cells': {'complete-product': 2}}
        self.assertEqual(f.interaction_cells('CPU11-V001', r['interaction'], r), ['complete-product'])

    def test_rewritten_interaction_is_not_a_match(self):
        with self.assertRaises(f.EvidenceError):
            f.interaction_cells('CPU11-V001', 'original full cross', {'interaction': 'separate axes', 'cells': {'x': 1}})

    def test_formal_groups_do_not_substitute(self):
        r = {'cells': {'forwarding_and_retirement/case/safety': 1}}
        with self.assertRaises(f.EvidenceError):
            f.interaction_cells('CPU11-G001', 'MSHR consumer/transport ownership × kill/refill/coherence', r)

    def test_checker_maps_exact_experiment(self):
        r = {'cells': {'early': 1, 'stale': 1}, 'experiments': [
            {'experiment': 'early_ftq_reuse', 'cell': 'early'}, {'experiment': 'obsolete_refill', 'cell': 'stale'}]}
        self.assertEqual(f.interaction_cells('CPU12-G002', 'early FTQ reuse rejection', r), ['early'])
        self.assertEqual(f.interaction_cells('CPU12-G002', 'obsolete refill rejection', r), ['stale'])

    def test_unobserved_gate_cell_rejected(self):
        r = {'cells': {'x': 0}, 'required_interactions': {'FTQ depth sweep': ['x']}}
        with self.assertRaises(f.EvidenceError): f.interaction_cells('CPU12-G003', 'FTQ depth sweep', r)

    def test_unknown_gate_interaction_rejected(self):
        with self.assertRaises(f.EvidenceError): f.interaction_cells('CPU12-G002', 'unmapped obligation', {'cells': {'x': 1}})

    def test_new_inapplicability_cannot_close_a_stage(self):
        doc = {'requirements': [{'id': 'CPU12-V001', 'status': 'not_applicable'}]}
        with patch.object(f.q, 'load', return_value=doc), self.assertRaises(f.EvidenceError):
            f.bind(12, {}, {})


if __name__ == '__main__':
    unittest.main()
