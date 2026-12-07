#!/usr/bin/env python3
"""Reporter sensitivity tests; synthetic parser fixtures are never DUT evidence."""
import importlib.util
import itertools
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

SPEC=importlib.util.spec_from_file_location('frontend_report',Path(__file__).with_name('report-frontend-experiments.py'))
REPORT=importlib.util.module_from_spec(SPEC);SPEC.loader.exec_module(REPORT)

class ExperimentReporterTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory();self.root=Path(self.tmp.name)
        self.logs={};self.inventory={'tiers':{},'runs':[]}
        for ftq,pf,seed in itertools.product((2,8),(0,1),(1,42)):
            tier=f'ablation-ftq{ftq}-pf{pf}';name=f'{tier}-seed-{seed}'
            self.inventory['tiers'][tier]={'parameters':{'FTQ':ftq,'PREFETCH':pf}}
            self.inventory['runs'].append({'name':name,'tier':tier,'args':[f'+SEED={seed}']})
            lines=[]
            for profile,prediction,latency in itertools.product(REPORT.PROFILES,(0,1),REPORT.LATENCIES):
                metrics={key:0 for key in REPORT.MEASUREMENT_FIELDS}
                metrics.update(profile=profile,variant=0,ftq=ftq,prefetch=pf,prediction=prediction,latency=latency,seed=seed,cycles=10+latency,retired=4,requests=3,max_ftq=1,prefetch_requests=pf)
                lines.append('CPU12_EXPERIMENT '+' '.join(f'{k}={v}'for k,v in metrics.items()))
                identity=f'profile={profile} variant=0 prediction={prediction} latency={latency}'
                lines.append(f'CPU12_ARCH {identity} pc=80000020 order=4 csr=012345 registers='+('0'*16+':'+'0'*16+',')*32)
                lines.append(f'CPU12_ARCH_MEM {identity} bytes=0000000080000000:85,0000000080000001:00,')
            self.logs[name]='\n'.join(lines)+'\n'
        for seed in (1,42):
            name=f'predictor-matrix-seed-{seed}'
            self.inventory['runs'].append({'name':name,'tier':'predictor-matrix','args':[f'+SEED={seed}']})
            self.logs[name]='\n'.join(f'CPU12_PREDICTOR_EXPERIMENT trace={n} predictions=256 static_correct=100 fast_correct=125 backing_correct=130 checks=1000 allocations=20 aging=4'for n in range(8))+'\n'
        self.base='ablation-ftq2-pf0-seed-1'
        self.script=self.root/'cores/cpu12/verification/report-frontend-experiments.py'
        for name in ('tools/evidence.py','cores/cpu12/verification/contract.md','cores/cpu12/verification/interface.md',str(self.script.relative_to(self.root))):
            p=self.root/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_text('unit-test fixture only\n')

    def tearDown(self):self.tmp.cleanup()

    def run_report(self):
        p=self.root/'cores/cpu12/verification/sources.json';p.write_text(json.dumps(self.inventory))
        for name,text in self.logs.items():
            p=self.root/f'build/cpu12/results/{name}.log';p.parent.mkdir(parents=True,exist_ok=True);p.write_text(text)
        # Provenance validity has its own evidence.py tests. These tests isolate
        # measurement parsing, finite inventory and architectural comparisons.
        with patch.object(REPORT,'ROOT',self.root),patch.object(REPORT,'SCRIPT',self.script),patch.object(REPORT,'capture',side_effect=lambda log,tier,name,args,hashes:{'name':name,'tier':tier}):
            return REPORT.recompute()

    def reject(self):
        with self.assertRaises(REPORT.EvidenceError):self.run_report()

    def test_complete_product(self):
        r=self.run_report();self.assertEqual((r['defined'],r['hit']),(192,192));self.assertEqual(len(r['measurements']),384);self.assertEqual(r['architectural_equivalence']['matched_groups'],16)
    def test_ipc_excludes_terminal_trap(self):
        r=self.run_report();row=r['measurements']['workload=8,ftq=2,prefetch=0,prediction=0,latency=0,seed=1']
        self.assertEqual(row['architectural_instructions'],3);self.assertEqual(row['ipc'],0.3);self.assertEqual(row['retirement_event_rate'],0.4)
    def test_measurement_retirement_count_matches_snapshot(self):self.logs[self.base]=self.logs[self.base].replace('retired=4','retired=5',1);self.reject()
    def test_terminal_trap_alone_is_vacuous(self):self.logs[self.base]=self.logs[self.base].replace('retired=4','retired=1',1);self.reject()
    def test_missing_measurement(self):self.logs[self.base]=self.logs[self.base].replace('CPU12_EXPERIMENT ','REMOVED ',1);self.reject()
    def test_duplicate_measurement(self):self.logs[self.base]+=next(x for x in self.logs[self.base].splitlines()if x.startswith('CPU12_EXPERIMENT'))+'\n';self.reject()
    def test_missing_architecture(self):self.logs[self.base]=self.logs[self.base].replace('CPU12_ARCH ','REMOVED ',1);self.reject()
    def test_missing_memory(self):self.logs[self.base]=self.logs[self.base].replace('CPU12_ARCH_MEM ','REMOVED ',1);self.reject()
    def test_architectural_register_divergence(self):self.logs[self.base]=self.logs[self.base].replace('registers=0000000000000000','registers=0000000000000001',1);self.reject()
    def test_architectural_csr_divergence(self):self.logs[self.base]=self.logs[self.base].replace('csr=012345','csr=012346',1);self.reject()
    def test_architectural_byte_divergence(self):self.logs[self.base]=self.logs[self.base].replace('0000000080000000:85','0000000080000000:84',1);self.reject()
    def test_retirement_count_divergence(self):self.logs[self.base]=self.logs[self.base].replace('order=4','order=5',1);self.reject()
    def test_missing_measurement_counter(self):self.logs[self.base]=self.logs[self.base].replace(' drops=0','',1);self.reject()
    def test_unexpected_counter(self):self.logs[self.base]=self.logs[self.base].replace('CPU12_EXPERIMENT ','CPU12_EXPERIMENT invented=1 ',1);self.reject()
    def test_wrong_compiled_parameters(self):self.inventory['tiers']['ablation-ftq2-pf0']['parameters']['FTQ']=4;self.reject()
    def test_wrong_arguments(self):self.inventory['runs'][0]['args']=['+SEED=999'];self.reject()
    def test_wrong_measured_ftq(self):self.logs[self.base]=self.logs[self.base].replace('ftq=2','ftq=8',1);self.reject()
    def test_zero_retirements(self):self.logs[self.base]=self.logs[self.base].replace('retired=4','retired=0',1);self.reject()
    def test_impossible_occupancy(self):self.logs[self.base]=self.logs[self.base].replace('max_ftq=1','max_ftq=3',1);self.reject()
    def test_disabled_prefetch_traffic(self):self.logs[self.base]=self.logs[self.base].replace('prefetch_requests=0','prefetch_requests=1',1);self.reject()
    def test_duplicate_memory_address(self):self.logs[self.base]=self.logs[self.base].replace('0000000080000001:00','0000000080000000:00',1);self.reject()
    def test_short_register_snapshot(self):self.logs[self.base]=self.logs[self.base].replace(('0'*16+':'+'0'*16+','),'',1);self.reject()
    def test_missing_predictor_trace(self):self.logs['predictor-matrix-seed-1']=self.logs['predictor-matrix-seed-1'].replace('CPU12_PREDICTOR_EXPERIMENT ','REMOVED ',1);self.reject()
    def test_duplicate_predictor_trace(self):self.logs['predictor-matrix-seed-1']=self.logs['predictor-matrix-seed-1'].replace('trace=1','trace=0',1);self.reject()
    def test_impossible_predictor_accuracy(self):self.logs['predictor-matrix-seed-1']=self.logs['predictor-matrix-seed-1'].replace('fast_correct=125','fast_correct=257',1);self.reject()
    def test_zero_predictor_checks(self):self.logs['predictor-matrix-seed-1']=self.logs['predictor-matrix-seed-1'].replace('checks=1000','checks=0',1);self.reject()
    def test_missing_predictor_layer(self):self.logs['predictor-matrix-seed-1']=self.logs['predictor-matrix-seed-1'].replace(' static_correct=100','',1);self.reject()
    def test_trace_set_mismatch(self):self.logs['predictor-matrix-seed-1']=self.logs['predictor-matrix-seed-1'].replace('trace=7','trace=99',1);self.reject()
    def test_same_undefined_trace_in_both_runs(self):
        for seed in (1,42):
            name=f'predictor-matrix-seed-{seed}';self.logs[name]=self.logs[name].replace('trace=7','trace=99',1)
        self.reject()
    def test_extra_trace_in_both_runs(self):
        for seed in (1,42):
            name=f'predictor-matrix-seed-{seed}';self.logs[name]+=self.logs[name].splitlines()[0].replace('trace=0','trace=8')+'\n'
        self.reject()
    def test_changed_predictor_denominator(self):self.logs['predictor-matrix-seed-1']=self.logs['predictor-matrix-seed-1'].replace('predictions=256','predictions=255',1);self.reject()
    def test_negative_predictor_allocation_count(self):self.logs['predictor-matrix-seed-1']=self.logs['predictor-matrix-seed-1'].replace('allocations=20','allocations=-1',1);self.reject()
    def test_duplicate_field(self):
        with self.assertRaises(REPORT.EvidenceError):REPORT.fields('a=1 a=2')
    def test_negative_counter(self):
        with self.assertRaises(REPORT.EvidenceError):REPORT.numeric('counter=-1')

if __name__=='__main__':unittest.main()
