#!/usr/bin/env python3
"""Adversarial tests of CPU13 qualification acceptance, not CPU simulation.

The original manifest, requirement interactions and UVM definitions are real
repository inputs. Small artificial records exercise individual acceptance
boundaries without claiming that a compiler, simulator or solver executed them.
Where build artifacts exist, the optional integration test uses the complete
unmocked canonical validator. These tests never write qualification evidence or
change source files, logs, coverage databases or the requirement ledger.
"""
from __future__ import annotations

from contextlib import ExitStack, contextmanager
import copy
import hashlib
import importlib.util
import itertools
import json
from pathlib import Path
import re
import subprocess
import tempfile
import unittest
from unittest.mock import patch


FILE = Path(__file__).with_name('finish-cpu13.py')
spec = importlib.util.spec_from_file_location('finish_cpu13_under_test', FILE)
finish = importlib.util.module_from_spec(spec)
spec.loader.exec_module(finish)
q = finish.q
ROOT = finish.ROOT
MANIFEST = finish.advanced.read_manifest(13)
BASELINE = q.load(ROOT/'cores/cpu13/verification/canonical-baseline.json')
REQUIREMENTS = q.load(ROOT/'cores/cpu13/verification/requirements.json')
ORIGINAL_LOAD = q.load


@contextmanager
def requirement_input(document):
    """Substitute only an in-memory candidate ledger, preserving the baseline."""
    location = ROOT/'cores/cpu13/verification/requirements.json'
    with patch.object(q, 'load', side_effect=lambda p: copy.deepcopy(document)
                      if p == location else ORIGINAL_LOAD(p)):
        yield


class OriginalContracts(unittest.TestCase):
    def setUp(self):
        self.manifest = copy.deepcopy(MANIFEST)

    def check(self):
        q.baseline(13, self.manifest)

    def test_current_original_contract_is_accepted(self):
        self.check()

    def test_removed_original_run_is_rejected(self):
        self.manifest['runs'].pop(0)
        with self.assertRaisesRegex(q.EvidenceError, 'original canonical run removed'):
            self.check()

    def test_duplicate_original_run_is_rejected(self):
        self.manifest['runs'].append(copy.deepcopy(self.manifest['runs'][0]))
        with self.assertRaisesRegex(q.EvidenceError, 'duplicate canonical run'):
            self.check()

    def test_changed_seed_command_is_rejected(self):
        self.manifest['runs'][0]['args'].append('+SEED=999')
        with self.assertRaisesRegex(q.EvidenceError, 'original run contract changed'):
            self.check()

    def test_positive_cannot_be_reclassified_as_checker_negative(self):
        self.manifest['runs'][0]['standalone_fatal'] = 'UNEXPECTED_ABORT'
        with self.assertRaisesRegex(q.EvidenceError, 'classification changed'):
            self.check()

    def test_run_override_cannot_weaken_an_original_tier_minimum(self):
        for run in self.manifest['runs']:
            minimum = self.manifest['tiers'][run['tier']].get('minimum', {})
            if minimum:
                name, value = next(iter(minimum.items()))
                run.setdefault('minimum', {})[name] = value - 1
                break
        else:
            self.fail('test requires an original tier minimum')
        with self.assertRaisesRegex(q.EvidenceError, 'original effective minimum weakened'):
            self.check()

    def test_run_override_cannot_change_an_original_exact_observation(self):
        for run in self.manifest['runs']:
            exact = self.manifest['tiers'][run['tier']].get('exact', {})
            if exact:
                name, value = next(iter(exact.items()))
                run.setdefault('exact', {})[name] = value + 1
                break
        else:
            self.fail('test requires an original exact obligation')
        with self.assertRaisesRegex(q.EvidenceError, 'original effective exact weakened'):
            self.check()

    def test_stronger_minimum_preserves_the_original_contract(self):
        for run in self.manifest['runs']:
            minimum = {**self.manifest['tiers'][run['tier']].get('minimum', {}),
                       **run.get('minimum', {})}
            if minimum:
                name, value = next(iter(minimum.items()))
                run.setdefault('minimum', {})[name] = value + 1
                break
        self.check()

    def test_original_interaction_cannot_be_weakened(self):
        document = copy.deepcopy(REQUIREMENTS)
        document['requirements'][0]['required_interactions'] = ['Only an easy case.']
        with requirement_input(document), self.assertRaisesRegex(q.EvidenceError, 'mandatory interaction changed'):
            self.check()

    def test_original_requirement_cannot_be_removed(self):
        document = copy.deepcopy(REQUIREMENTS)
        document['requirements'].pop(0)
        with requirement_input(document), self.assertRaisesRegex(q.EvidenceError, 'requirement IDs'):
            self.check()


class CoverageContracts(unittest.TestCase):
    def test_original_covergroups_are_preserved(self):
        finish.required_coverage_sources(13, MANIFEST)

    def test_removing_an_inherited_coverage_source_is_rejected(self):
        manifest = copy.deepcopy(MANIFEST)
        manifest['coverage_sources'].remove('cores/cpu13/verification/uvm/cpu13_base_uvm_pkg.sv')
        with self.assertRaisesRegex(q.EvidenceError, 'coverage source removed'):
            finish.required_coverage_sources(13, manifest)

    def test_deleting_an_original_bin_is_rejected(self):
        paths = ['cores/cpu11/verification/uvm/cpu11_uvm_pkg.sv',
                 'cores/cpu12/verification/uvm/cpu12_uvm_pkg.sv',
                 'cores/cpu13/verification/uvm/cpu13_base_uvm_pkg.sv',
                 'cores/cpu13/verification/uvm/cpu13_uvm_pkg.sv']
        with tempfile.TemporaryDirectory(prefix='cpu13-coverage-gate-') as directory:
            root = Path(directory)
            for name in paths:
                target = root/name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes((ROOT/name).read_bytes())
            target = root/paths[2]
            text, count = re.subn(r'\bbins\s+\w+\s*=\s*[^;]+;', '', target.read_text(), count=1)
            self.assertEqual(count, 1, 'a real original bin must be removed')
            target.write_text(text)
            with patch.object(finish, 'ROOT', root), self.assertRaisesRegex(q.EvidenceError, 'covergroup definition'):
                finish.required_coverage_sources(13, MANIFEST)

    def test_unhit_ordinary_bin_is_rejected_even_if_summary_agrees(self):
        bins = {'ordinary': {'defined': 2, 'hit': 1, 'unhit': ['original-bin']},
                'illegal': {'defined': 1, 'hit': 0, 'unhit': ['illegal-bin']}}
        with self.assertRaisesRegex(q.EvidenceError, 'unobserved bins'):
            finish.exact_bins(bins, copy.deepcopy(bins))

    def test_illegal_positive_hit_is_rejected(self):
        bins = {'ordinary': {'defined': 1, 'hit': 1, 'unhit': []},
                'illegal': {'defined': 1, 'hit': 1, 'unhit': []}}
        with self.assertRaisesRegex(q.EvidenceError, 'illegal functional coverage'):
            finish.exact_bins(bins, copy.deepcopy(bins))

    def test_summary_cannot_invent_a_raw_bin_hit(self):
        raw = {'ordinary': {'defined': 1, 'hit': 0, 'unhit': ['original-bin']},
               'illegal': {'defined': 1, 'hit': 0, 'unhit': ['illegal-bin']}}
        summary = copy.deepcopy(raw)
        summary['ordinary'].update(hit=1, unhit=[])
        with self.assertRaisesRegex(q.EvidenceError, 'differs from the raw'):
            finish.exact_bins(summary, raw)


class CampaignAcceptance(unittest.TestCase):
    """Exercise summary aggregation after the source-bound per-run boundary."""
    def setUp(self):
        self.manifest = {'runs': [{'name': n, 'tier': 'uvm'} for n in ('first', 'second')],
                         'tiers': {'uvm': {}}, 'coverage_sources': ['fixture.sv']}
        self.sources = {'fixture.sv': 'a'*64}
        self.adapter = 'tools/cpu13-resume.py'
        self.adapter_sha = q.digest(ROOT/self.adapter)
        self.records = {}
        self.build = {'schema_version': 1, 'inputs': {'tool': {'version': 'gate-fixture'},
                                                      'source_hashes': self.sources}}
        self.provenance = {}
        rows = []
        for run in self.manifest['runs']:
            name = run['name']
            record = dict(name=name, tier='uvm', result='pass', command=['fixture', name],
                          log=name+'.log', log_sha256='b'*64,
                          run_provenance=name+'.run.json', run_provenance_sha256='c'*64,
                          build_manifest='fixture-build.json', build_fingerprint='d'*64,
                          runner_hashes={self.adapter: self.adapter_sha})
            self.records[name] = (record, dict(self.sources), 'fixture observations')
            self.provenance[name+'.run.json'] = {'coverage': name+'.dat.gz', 'coverage_sha256': 'e'*64,
                                                'runner_hashes': record['runner_hashes']}
            rows.append(dict(record, observations={'checks': 1}, provenance_sha256='c'*64,
                             **self.provenance[name+'.run.json']))
            rows[-1].pop('runner_hashes')  # The unchanged original summary has build identities only.
        self.summary = {'cpu': 13, 'status': 'recorded_passing_campaign', 'runs': rows,
                        'builds': {'uvm': {'schema_version': 1}}, 'tool_versions': ['gate-fixture'],
                        'source_hashes': dict(self.sources),
                        'functional_coverage': {
                            'ordinary': {'defined': 1, 'hit': 1, 'unhit': [], 'counts': {'bin': 2}},
                            'ignore': {'defined': 0, 'hit': 0, 'unhit': [], 'counts': {}},
                            'illegal': {'defined': 1, 'hit': 0, 'unhit': ['illegal'], 'counts': {'illegal': 0}}}}

    def check(self):
        def load(path):
            if path.name == 'summary.json':
                return self.summary
            if path.name == 'fixture-build.json':
                return self.build
            return self.provenance[path.name]
        digest = q.digest
        with ExitStack() as stack:
            stack.enter_context(patch.object(finish.advanced, 'read_manifest', return_value=self.manifest))
            stack.enter_context(patch.object(q, 'baseline'))
            stack.enter_context(patch.object(finish, 'required_coverage_sources'))
            stack.enter_context(patch.object(q, 'load', side_effect=load))
            stack.enter_context(patch.object(q, 'digest', side_effect=lambda path:
                hashlib.sha256(json.dumps(self.summary, sort_keys=True).encode()).hexdigest()
                if path.name == 'summary.json' else digest(path)))
            stack.enter_context(patch.object(q, 'local', side_effect=lambda name: ROOT/name))
            stack.enter_context(patch.object(q, 'validate_canonical', side_effect=lambda cpu, manifest, name: self.records[name]))
            stack.enter_context(patch.object(finish.advanced, 'validate_log', return_value={'checks': 1}))
            stack.enter_context(patch.object(finish.advanced, 'functional_bins', return_value={
                'ordinary': {'bin': 1}, 'ignore': {}, 'illegal': {'illegal': 0}}))
            return finish.campaign(13)

    def test_complete_consistent_gate_inputs_are_accepted(self):
        record = self.check()
        self.assertEqual((record['defined'], record['positive_runs']), (2, 2))

    def test_execution_adapter_is_bound_without_changing_original_build_summary(self):
        self.assertNotIn(self.adapter, self.summary['source_hashes'])
        certificate = self.check()
        self.assertEqual(certificate['source_hashes'][self.adapter], self.adapter_sha)
        self.assertEqual(certificate['runs']['first']['runner_hashes'][self.adapter], self.adapter_sha)
        self.assertNotIn(self.adapter, self.summary['source_hashes'])

    def test_conflicting_execution_adapter_versions_are_rejected(self):
        self.records['second'][0]['runner_hashes'][self.adapter] = 'f'*64
        with self.assertRaises(q.EvidenceError):
            self.check()

    def test_execution_runner_cannot_overwrite_a_build_source(self):
        self.records['first'][0]['runner_hashes']['fixture.sv'] = 'f'*64
        with self.assertRaisesRegex(q.EvidenceError, 'build/runner source collision'):
            self.check()

    def test_omitted_canonical_outcome_is_rejected(self):
        self.summary['runs'].pop()
        with self.assertRaisesRegex(q.EvidenceError, 'summary omits'):
            self.check()

    def test_invented_canonical_outcome_is_rejected(self):
        self.summary['runs'].append({'name': 'invented'})
        with self.assertRaisesRegex(q.EvidenceError, 'summary omits'):
            self.check()

    def test_duplicate_canonical_outcome_is_rejected(self):
        self.summary['runs'].append(copy.deepcopy(self.summary['runs'][0]))
        with self.assertRaisesRegex(q.EvidenceError, 'duplicate campaign'):
            self.check()

    def test_reordered_canonical_outcomes_are_rejected(self):
        self.summary['runs'].reverse()
        with self.assertRaisesRegex(q.EvidenceError, 'reorders'):
            self.check()

    def test_falsified_outcome_is_rejected(self):
        self.summary['runs'][0]['result'] = 'expected_failure'
        with self.assertRaisesRegex(q.EvidenceError, 'differs from its validated execution'):
            self.check()

    def test_falsified_observation_is_rejected(self):
        self.summary['runs'][0]['observations']['checks'] = 9000
        with self.assertRaisesRegex(q.EvidenceError, 'differs from its validated execution'):
            self.check()

    def test_mixed_source_snapshots_are_rejected(self):
        self.records['second'][1]['fixture.sv'] = 'f'*64
        with self.assertRaisesRegex(q.EvidenceError, 'mixes different source snapshots'):
            self.check()

    def test_replaced_coverage_identity_is_rejected(self):
        self.summary['runs'][0]['coverage_sha256'] = 'f'*64
        with self.assertRaisesRegex(q.EvidenceError, 'coverage identity differs'):
            self.check()

    def test_invented_merged_bin_hit_is_rejected(self):
        self.summary['functional_coverage']['ordinary']['counts']['bin'] = 999
        with self.assertRaisesRegex(q.EvidenceError, 'differs from the raw'):
            self.check()


ALIASES = {'sets': 'opcache_sets', 'ways': 'opcache_ways', 'decoded_operations': 'decoded',
           'fresh_operations': 'fresh', 'hit_operations': 'hit', 'decoder_active_cycles': 'decoder_cycles',
           'decoder_active_lanes': 'decoder_lanes', 'source_switches': 'switches',
           'source_switch_bubbles': 'switch_bubbles', 'fill_installs': 'fills', 'fill_rejects': 'rejects'}


def metric_row(mode, **coordinates):
    """Minimal arithmetic-consistent gate data; deliberately not a CPU model."""
    return dict(mode=mode, sets=4, ways=2, cycles=10, retirement_records=4,
                architectural_instructions=4, allocated_original_operations=4,
                issued_original_operations=4, execution_requests=4, fused_executions=0,
                ordinary_execution_requests=4, memory_execution_requests=0,
                decoded_operations=4, fresh_operations=4, hit_operations=0,
                decoder_active_cycles=1, decoder_active_lanes=4, source_switches=0,
                source_switch_bubbles=0, occupancy=1, valid_slots=4, fragmented_slots=0,
                fill_installs=1, fill_rejects=0, seed=1, **coordinates)


def metric_line(prefix, row, aliases=False):
    return prefix+' '.join(f'{ALIASES.get(k, k) if aliases else k}={v}' for k, v in row.items())


class ExperimentAcceptance(unittest.TestCase):
    def setUp(self):
        self.ablation = [metric_row(m, profile=p, step=s, latency=l)
                         for p,m,s,l in itertools.product(range(10), range(4), range(2), (0,7))]
        self.capacity = [metric_row(m, groups=g, alignment=a, body_bytes=g*14,
                                   body_instructions=g*4, iterations=24, observed_groups=g,
                                   full_groups=g, partial_groups=0, set0_groups=g,
                                   set1_groups=0, set2_groups=0, set3_groups=0,
                                   max_occupancy=1, max_valid_slots=4, max_fragmented_slots=0,
                                   loop_hit_operations=0, loop_fresh_operations=4)
                         for g,a,m in itertools.product((4,8,12), (0,2,4,6), range(4))]
        self.manifest = {'runs': [{'name': 'ablation', 'tier': 'decode-ablation'},
                                  {'name': 'capacity', 'tier': 'capacity'}],
                         'tiers': {'decode-ablation': {'top': 'cpu13_ablation_tb'},
                                   'capacity': {'top': 'cpu13_capacity_tb'}}}
        self.edit = lambda name, text: text
        self.adapter = 'tools/cpu13-resume.py'
        self.adapter_sha = q.digest(ROOT/self.adapter)
        self.runners = {name: {self.adapter: self.adapter_sha} for name in ('ablation', 'capacity')}

    def check(self):
        def validate(cpu, manifest, name):
            rows, prefix, aliases = (self.ablation, 'CPU13_EXPERIMENT ', True) if name == 'ablation' else (
                self.capacity, 'CPU13_CAPACITY ', False)
            text = '\n'.join(metric_line(prefix, row, aliases) for row in rows)
            return {'name': name, 'runner_hashes': self.runners[name]}, {}, self.edit(name, text)
        with patch.object(finish.advanced, 'read_manifest', return_value=self.manifest), \
                patch.object(q, 'validate_canonical', side_effect=validate):
            return finish.experiments({})

    def test_complete_products_and_original_metric_aliases_are_accepted(self):
        result = self.check()
        self.assertEqual(result['defined'], 160+48)
        row = result['observations']['ablation'][0]
        self.assertIn('decoded_operations', row)
        self.assertNotIn('decoded', row)

    def test_experiment_certificate_includes_execution_adapter_identity(self):
        self.assertEqual(self.check()['source_hashes'][self.adapter], self.adapter_sha)

    def test_experiments_cannot_merge_different_execution_adapter_versions(self):
        self.runners['capacity'][self.adapter] = 'f'*64
        with self.assertRaisesRegex(q.EvidenceError, 'experiment mixes different source snapshots'):
            self.check()

    def test_ambiguous_original_and_canonical_aliases_are_rejected(self):
        self.edit = lambda name, text: text.replace(' decoded=4', ' decoded=4 decoded_operations=4', 1)
        with self.assertRaisesRegex(q.EvidenceError, 'ambiguous or missing'):
            self.check()

    def test_missing_original_alias_is_rejected(self):
        self.edit = lambda name, text: text.replace(' decoder_cycles=1', '', 1)
        with self.assertRaisesRegex(q.EvidenceError, 'ambiguous or missing'):
            self.check()

    def test_duplicate_metric_field_is_rejected(self):
        self.edit = lambda name, text: text.replace(' cycles=10', ' cycles=10 cycles=10', 1)
        with self.assertRaisesRegex(q.EvidenceError, 'duplicate experiment field'):
            self.check()

    def test_missing_ablation_mode_cell_is_rejected(self):
        self.ablation.pop()
        with self.assertRaisesRegex(q.EvidenceError, 'four-mode architectural measurement product incomplete'):
            self.check()

    def test_duplicate_ablation_mode_cell_is_rejected(self):
        self.ablation.append(dict(self.ablation[0]))
        with self.assertRaisesRegex(q.EvidenceError, 'four-mode architectural measurement product incomplete'):
            self.check()

    def test_invented_ablation_coordinate_is_rejected(self):
        self.ablation[0]['profile'] = 999
        with self.assertRaisesRegex(q.EvidenceError, 'four-mode architectural measurement product incomplete'):
            self.check()

    def test_missing_capacity_mode_cell_is_rejected(self):
        self.capacity.pop()
        with self.assertRaisesRegex(q.EvidenceError, 'loop-size/alignment/four-mode product incomplete'):
            self.check()

    def test_default_capacity_geometry_cannot_be_substituted(self):
        self.capacity[0]['sets'] = 16
        with self.assertRaisesRegex(q.EvidenceError, 'declared default hardware'):
            self.check()

    def test_collapsing_fused_original_instruction_count_is_rejected(self):
        self.ablation[0]['fused_executions'] = 1
        with self.assertRaisesRegex(q.EvidenceError, 'issue and actual execution accounting disagree'):
            self.check()

    def test_missing_decoded_source_operations_are_rejected(self):
        self.ablation[0]['fresh_operations'] = 3
        with self.assertRaisesRegex(q.EvidenceError, 'decoded-source count'):
            self.check()

    def test_hit_operations_while_cache_disabled_are_rejected(self):
        self.ablation[0].update(fresh_operations=3, hit_operations=1)
        with self.assertRaisesRegex(q.EvidenceError, 'disabled decoded cache'):
            self.check()

    def test_no_capacity_campaign_is_rejected(self):
        self.manifest['runs'].pop()
        with self.assertRaisesRegex(q.EvidenceError, 'capacity.*absent'):
            self.check()


class RequirementBinding(unittest.TestCase):
    def setUp(self):
        self.document = copy.deepcopy(REQUIREMENTS)
        self.bindings = {}
        self.output = {}
        for row in self.document['requirements']:
            if row['id'] == 'CPU13-V008':
                continue
            name = 'gate-fixture-'+row['id']
            self.bindings[row['id']] = name
            self.output[name] = {'cells': {'gate-cell': 1}}
            if row['required_interactions']:
                self.output[name]['interaction'] = row['required_interactions'][0]

    def check(self):
        with requirement_input(self.document):
            return finish.bind(self.output, self.bindings)

    def test_only_original_optional_requirement_remains_excluded(self):
        result = self.check()
        self.assertEqual({r['id'] for r in result['requirements'] if r['status']=='not_applicable'}, {'CPU13-V008'})
        self.assertEqual(sum(r['status']=='checked' for r in result['requirements']), 12)

    def test_another_mandatory_requirement_cannot_be_excluded(self):
        self.document['requirements'][0]['status'] = 'not_applicable'
        with self.assertRaisesRegex(q.EvidenceError, 'only the original conditional'):
            self.check()

    def test_v008_cannot_silently_become_mandatory_without_its_evidence(self):
        next(r for r in self.document['requirements'] if r['id']=='CPU13-V008')['status'] = 'open'
        with self.assertRaisesRegex(q.EvidenceError, 'only the original conditional'):
            self.check()

    def test_missing_original_binding_is_rejected(self):
        self.bindings.pop('CPU13-V001')
        with self.assertRaisesRegex(q.EvidenceError, 'all original applicable'):
            self.check()

    def test_invented_requirement_binding_is_rejected(self):
        self.bindings['CPU13-V999'] = 'invented'
        with self.assertRaisesRegex(q.EvidenceError, 'all original applicable'):
            self.check()

    def test_certificate_for_another_interaction_is_rejected(self):
        self.output[self.bindings['CPU13-V001']]['interaction'] = 'Wrong interaction'
        with self.assertRaisesRegex(q.EvidenceError, 'exact original interaction'):
            self.check()


class FusionGuardAcceptance(unittest.TestCase):
    """The final gate revalidates existing guard evidence and cannot waive it."""
    def setUp(self):
        self.record = {'schema_version': 1, 'cpu': 13, 'status': 'pass',
                       'positive_runs': 8, 'positive_programs': 16, 'expected_guard_failures': 8,
                       'source_hashes': {'tools/test-cpu13-fusion-smoke.py': 'a'*64}}

    def check(self):
        with patch.object(finish.subprocess, 'run') as run, \
                patch.object(q, 'digest', return_value='b'*64), \
                patch.object(q, 'load', return_value=self.record):
            result = finish.fusion_smoke_guards()
            run.assert_called_once_with(
                [finish.sys.executable, str(ROOT/'tools/test-cpu13-fusion-smoke.py'), '--validate'],
                cwd=ROOT, check=True, timeout=300)
            return result

    def test_complete_guard_record_is_revalidated_without_simulation(self):
        self.assertEqual(self.check(), (self.record, 'b'*64))

    def test_nonpassing_guard_record_is_rejected(self):
        self.record['status'] = 'partial'
        with self.assertRaisesRegex(q.EvidenceError, 'eight exact fusion guard rejections are mandatory'):
            self.check()

    def test_missing_or_partial_guard_counts_are_rejected(self):
        for key in ('positive_runs', 'positive_programs', 'expected_guard_failures'):
            value = self.record[key]
            for missing in (True, False):
                with self.subTest(key=key, missing=missing):
                    if missing:
                        self.record.pop(key)
                    else:
                        self.record[key] = value - 1
                    with self.assertRaisesRegex(q.EvidenceError, 'eight exact fusion guard rejections are mandatory'):
                        self.check()
                    self.record[key] = value

    def test_missing_guard_source_identities_are_rejected(self):
        self.record['source_hashes'] = {}
        with self.assertRaisesRegex(q.EvidenceError, 'guard source identities are missing'):
            self.check()

    def test_missing_guard_certificate_is_rejected(self):
        with patch.object(finish.subprocess, 'run'), \
                patch.object(q, 'digest', return_value='b'*64), \
                patch.object(q, 'load', side_effect=FileNotFoundError('missing guard certificate')), \
                self.assertRaises(FileNotFoundError):
            finish.fusion_smoke_guards()

    def test_stale_guard_revalidation_failure_is_not_replaced_by_pass_label(self):
        with patch.object(finish.subprocess, 'run',
                          side_effect=subprocess.CalledProcessError(1, ['guard', '--validate'])), \
                patch.object(q, 'digest', return_value='b'*64), \
                patch.object(q, 'load', return_value=self.record) as load, \
                self.assertRaises(subprocess.CalledProcessError):
            finish.fusion_smoke_guards()
        load.assert_not_called()


class FusionGuardStampAcceptance(unittest.TestCase):
    """Exercise supplemental acceptance after the generic run-stamp boundary."""
    @classmethod
    def setUpClass(cls):
        cls.guard = finish.module('fusion_guard_stamp_checks', ROOT/'tools/test-cpu13-fusion-smoke.py')

    def setUp(self):
        self.stack = ExitStack()
        self.addCleanup(self.stack.close)
        directory = self.stack.enter_context(tempfile.TemporaryDirectory(prefix='cpu13-guard-stamp-'))
        self.stack.enter_context(patch.object(self.guard, 'DIRECTORY', Path(directory)))
        self.run = next(run for run in MANIFEST['runs'] if run['name'] == 'smoke-seed-1-f1c0')
        self.binary = finish.advanced.binary_path(13, 'uvm', MANIFEST['tiers']['uvm'])
        self.control = {'run_provenance_sha256': 'a'*64}
        self.configure(1)

    def configure(self, skipped):
        self.skipped = skipped
        _, command, self.log, _ = self.guard.guard_configuration(MANIFEST, self.run, self.binary, skipped)
        self.log.write_text('UVM_FATAL fixture.sv(1) @ 100: reporter [CPU13_FUSION_EMPTY] omitted stimulus\n'
                            'UVM_WARNING : 0\nUVM_ERROR : 0\nUVM_FATAL : 1\n')
        Path(str(self.log)+'.run.json').write_text('{"scope":"acceptance fixture, not execution evidence"}\n')
        self.stamp = {'cpu': 13, 'tier': 'uvm', 'result': 'expected_failure',
                      'command': command, 'coverage': None, 'coverage_sha256': None,
                      'binary_sha256': 'b'*64, 'build_fingerprint': 'c'*64,
                      'runner_hashes': {finish.advanced.relative(path): q.digest(path)
                          for path in [*self.guard.RUNNERS, Path(self.guard.evidence.__file__).resolve()]},
                      'guard_execution': {'policy': self.guard.POLICY, 'completed': True,
                          'skipped_program': skipped, 'positive_control': self.run['name'],
                          'positive_provenance_sha256': self.control['run_provenance_sha256'],
                          'timeout_seconds': 600, 'elapsed_seconds': 1.0, 'exit_code': 0}}

    def check(self):
        # Only generic stamp/build I/O is replaced; exact UVM log acceptance,
        # per-program parsing, command construction and source checks are real.
        with patch.object(self.guard, 'validate_run', return_value=self.stamp):
            return self.guard.validate_guard(MANIFEST, self.run, self.binary, self.skipped, self.control)

    def test_complete_first_program_guard_stamp_is_accepted(self):
        self.assertEqual(self.check()['observations']['expected_fatal'], 'CPU13_FUSION_EMPTY')

    def test_omitting_any_mandatory_runner_identity_is_rejected(self):
        for path in list(self.stamp['runner_hashes']):
            with self.subTest(path=path):
                checksum = self.stamp['runner_hashes'].pop(path)
                with self.assertRaisesRegex(q.EvidenceError, 'current helper/validator source identity'):
                    self.check()
                self.stamp['runner_hashes'][path] = checksum

    def test_failed_process_is_not_credited_from_an_intended_fatal_log(self):
        self.stamp['guard_execution']['exit_code'] = 1
        with self.assertRaisesRegex(q.EvidenceError, 'completion/control/exit identity'):
            self.check()

    def test_partial_fatal_log_without_final_summary_is_rejected(self):
        self.log.write_text('UVM_FATAL fixture.sv(1) @ 100: reporter [CPU13_FUSION_EMPTY] omitted stimulus\n')
        with self.assertRaisesRegex(q.EvidenceError, 'UVM_WARNING summary'):
            self.check()

    def test_second_program_rejection_requires_first_program_success(self):
        self.configure(2)
        with self.assertRaisesRegex(q.EvidenceError, 'missing or extra smoke program observations'):
            self.check()


class AggregateAcceptance(unittest.TestCase):
    """The aggregate must preserve simulation/proof provenance agreement."""
    def setUp(self):
        self.source = 'cores/cpu13/rtl/cpu13_core.sv'
        self.checksum = q.digest(ROOT/self.source)
        self.canonical = {'source_hashes': {self.source: self.checksum}, 'defined': 2,
                          'positive_runs': 2, 'checker_negatives': 0}
        self.matrix = {'source_hashes': {self.source: self.checksum}, 'cells': {'fixture': 1}}
        self.inherited = copy.deepcopy(self.matrix)
        self.proof = {'kind': 'actual_rtl_bounded_formal', 'status': 'pass',
                      'safety_cases': 14, 'reached_covers': 84,
                      'source_hashes': {self.source: self.checksum}}
        self.guard_source = 'tools/test-cpu13-fusion-smoke.py'
        self.guards = {'schema_version': 1, 'cpu': 13, 'status': 'pass',
                       'positive_runs': 8, 'positive_programs': 16, 'expected_guard_failures': 8,
                       'source_hashes': {self.source: self.checksum,
                                         self.guard_source: q.digest(ROOT/self.guard_source)}}
        self.change_guard_certificate = False
        self.change_guard_after_validation = False

    def check(self):
        name = 'cores/cpu13/verification/formal/evidence.json'
        guard_name = 'cores/cpu13/verification/evidence/fusion-smoke-guards.json'
        original_digest, original_local = q.digest, q.local
        with tempfile.TemporaryDirectory(prefix='cpu13-aggregate-gate-') as directory, ExitStack() as stack:
            proof_file = Path(directory)/'evidence.json'
            proof_file.write_text(json.dumps(self.proof))
            guard_file = Path(directory)/'guards.json'
            guard_file.write_text(json.dumps(self.guards))
            def load(path):
                if path == ROOT/name:
                    return copy.deepcopy(self.proof)
                if path == ROOT/guard_name:
                    return copy.deepcopy(self.guards)
                return ORIGINAL_LOAD(path)
            def digest(path):
                if path == ROOT/guard_name:
                    value = original_digest(guard_file)
                    if self.change_guard_certificate:
                        guard_file.write_text(guard_file.read_text() + '\n')
                    return value
                return original_digest(proof_file if path == ROOT/name else path)
            def validate(command, **kwargs):
                if self.change_guard_after_validation and command[1].endswith('/formal/run.py'):
                    guard_file.write_text(guard_file.read_text() + '\n')
            stack.enter_context(patch.object(finish, 'campaign', return_value=self.canonical))
            stack.enter_context(patch.object(q, 'matrices', return_value={'CPU13-V001': self.matrix}))
            stack.enter_context(patch.object(finish, 'inherited', return_value=self.inherited))
            stack.enter_context(patch.object(finish, 'negatives', return_value=self.matrix))
            stack.enter_context(patch.object(finish, 'experiments', return_value=self.matrix))
            stack.enter_context(patch.object(finish.subprocess, 'run', side_effect=validate))
            stack.enter_context(patch.object(q, 'load', side_effect=load))
            stack.enter_context(patch.object(q, 'digest', side_effect=digest))
            stack.enter_context(patch.object(q, 'local', side_effect=lambda p:
                proof_file if p == name else guard_file if p == guard_name else original_local(p)))
            return finish.records()

    def test_consistent_gate_inputs_bind_sources_and_full_formal_inventory(self):
        output, bindings = self.check()
        gate = output[bindings['CPU13-G001']]
        self.assertEqual((gate['safety_cases'], gate['reached_covers']), (14, 84))
        self.assertEqual(gate['source_hashes'][self.source], self.checksum)
        self.assertEqual(gate['canonical_outcomes'], self.canonical['defined'])
        self.assertEqual(gate['checker_negatives'], self.canonical['checker_negatives'])
        self.assertEqual((gate['fusion_smoke_programs'], gate['fusion_guard_negatives']), (16, 8))
        self.assertEqual(gate['cells']['fusion_smoke_nonvacuity'], 1)
        self.assertIn('cores/cpu13/verification/evidence/fusion-smoke-guards.json', gate['source_hashes'])

    def test_guard_certificate_cannot_use_another_rtl_snapshot(self):
        self.guards['source_hashes'][self.source] = 'f'*64
        with self.assertRaisesRegex(q.EvidenceError, 'simulation/fusion-smoke source snapshot collision'):
            self.check()

    def test_stale_guard_helper_source_is_rejected_by_final_rehash(self):
        self.guards['source_hashes'][self.guard_source] = 'f'*64
        with self.assertRaisesRegex(q.EvidenceError, 'qualification input changed during validation'):
            self.check()

    def test_guard_certificate_changed_during_aggregation_is_rejected(self):
        self.change_guard_certificate = True
        with self.assertRaisesRegex(q.EvidenceError, 'guard certificate changed during validation'):
            self.check()

    def test_guard_certificate_replaced_after_revalidation_is_rejected(self):
        self.change_guard_after_validation = True
        with self.assertRaisesRegex(q.EvidenceError, 'qualification input changed during validation'):
            self.check()

    def test_simulation_certificate_cannot_overwrite_another_source_identity(self):
        self.inherited['source_hashes'][self.source] = 'f'*64
        with self.assertRaisesRegex(q.EvidenceError, 'mixed qualification source snapshots'):
            self.check()

    def test_formal_certificate_cannot_use_another_rtl_snapshot(self):
        self.proof['source_hashes'][self.source] = 'f'*64
        with self.assertRaisesRegex(q.EvidenceError, 'simulation/formal source snapshot collision'):
            self.check()

    def test_stale_execution_adapter_source_is_rejected_by_final_rehash(self):
        self.canonical['source_hashes']['tools/cpu13-resume.py'] = 'f'*64
        with self.assertRaisesRegex(q.EvidenceError, 'qualification input changed during validation'):
            self.check()

    def test_missing_formal_safety_case_is_rejected(self):
        self.proof['safety_cases'] = 13
        with self.assertRaisesRegex(q.EvidenceError, 'all original actual-RTL safety cases'):
            self.check()

    def test_missing_reachability_witness_is_rejected(self):
        self.proof['reached_covers'] = 83
        with self.assertRaisesRegex(q.EvidenceError, 'all original actual-RTL safety cases'):
            self.check()

    def test_nonpassing_formal_report_is_rejected(self):
        self.proof['status'] = 'partial'
        with self.assertRaisesRegex(q.EvidenceError, 'all original actual-RTL safety cases'):
            self.check()


class AvailableArtifactIntegration(unittest.TestCase):
    def test_actual_source_bound_canonical_run_when_available(self):
        # Prefer a small complete actual run. A present stale artifact must fail,
        # never be recategorized as an unavailable positive control.
        name = 'fusion-seed-1'
        run = next(r for r in MANIFEST['runs'] if r['name'] == name)
        binary = finish.advanced.binary_path(13, run['tier'], MANIFEST['tiers'][run['tier']])
        log = ROOT/f'build/cpu13/results/{name}.log'
        if not all(p.is_file() for p in (binary, Path(str(binary)+'.build.json'), log, Path(str(log)+'.run.json'))):
            self.skipTest('complete actual fusion artifact is not present; deterministic gate tests remain active')
        record, bound, text = q.validate_canonical(13, MANIFEST, name)
        self.assertEqual(record['result'], 'pass')
        self.assertIn('cores/cpu13/rtl/cpu13_fused_execute.sv', bound)
        self.assertIn('CPU13_FUSION_PASS', text)


class CanonicalSupervisionAcceptance(unittest.TestCase):
    """Mutate only adapter metadata at the validated-run acceptance boundary."""
    @classmethod
    def setUpClass(cls):
        cls.name = 'fusion-seed-1'
        cls.configured = next(r for r in MANIFEST['runs'] if r['name'] == cls.name)
        binary = finish.advanced.binary_path(13, cls.configured['tier'], MANIFEST['tiers'][cls.configured['tier']])
        cls.log = ROOT/f'build/cpu13/results/{cls.name}.log'
        if not all(p.is_file() for p in (binary, Path(str(binary)+'.build.json'), cls.log, Path(str(cls.log)+'.run.json'))):
            raise unittest.SkipTest('complete actual fusion artifact is not present for supervision acceptance tests')
        cls.original = q.validate_run(cls.log, binary=binary)

    def setUp(self):
        self.record = copy.deepcopy(self.original)
        for path in ('tools/cpu13.py', 'tools/cpu13-resume.py', 'tools/cpu13-ci.py'):
            self.record['runner_hashes'][path] = q.digest(ROOT/path)
        self.record['host_supervision'] = {
            'policy': 'cpu13-exact-canonical-walltime-v1', 'run': self.name,
            'command': list(self.record['command']), 'timeout_seconds': 7200,
            'elapsed_seconds': 1.0, 'completed': True, 'exit_code': 0}

    def check(self):
        with patch.object(q, 'validate_run', return_value=self.record):
            return q.validate_canonical(13, MANIFEST, self.name)

    def test_complete_adapter_metadata_preserves_canonical_acceptance(self):
        record, build_sources, _ = self.check()
        self.assertEqual(record['result'], 'pass')
        self.assertEqual(record['runner_hashes'], self.record['runner_hashes'])
        self.assertNotIn('tools/cpu13-resume.py', build_sources)

    def test_adapter_identity_without_supervision_is_rejected(self):
        del self.record['host_supervision']
        with self.assertRaisesRegex(q.EvidenceError, 'missing or swapped host supervision'):
            self.check()

    def test_supervision_without_adapter_identity_is_rejected(self):
        del self.record['runner_hashes']['tools/cpu13-resume.py']
        with self.assertRaisesRegex(q.EvidenceError, 'lacks its adapter source identity'):
            self.check()

    def test_stale_adapter_identity_is_rejected(self):
        self.record['runner_hashes']['tools/cpu13-resume.py'] = 'f'*64
        with self.assertRaisesRegex(q.EvidenceError, 'current original/adapter/group source identity'):
            self.check()

    def test_missing_original_runner_identity_is_rejected(self):
        del self.record['runner_hashes']['tools/cpu13.py']
        with self.assertRaisesRegex(q.EvidenceError, 'current original/adapter/group source identity'):
            self.check()

    def test_changed_supervised_command_is_rejected(self):
        self.record['host_supervision']['command'].append('+OMIT_CASES')
        with self.assertRaisesRegex(q.EvidenceError, 'command/completion differs'):
            self.check()

    def test_successful_text_does_not_hide_failed_supervised_exit(self):
        self.record['host_supervision']['exit_code'] = 1
        with self.assertRaisesRegex(q.EvidenceError, 'positive run contains'):
            self.check()

    def test_supervision_cannot_shorten_canonical_deadline(self):
        self.record['host_supervision']['timeout_seconds'] = 599
        with self.assertRaisesRegex(q.EvidenceError, 'host timeout'):
            self.check()


if __name__ == '__main__':
    unittest.main()
