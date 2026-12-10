#!/usr/bin/env python3
"""Reject stale, malformed, incomplete, or wrong-checker confidence outcomes."""
import copy
import importlib.util
from pathlib import Path
import unittest
spec=importlib.util.spec_from_file_location('confidence_runner',Path(__file__).with_name('run.py'))
runner=importlib.util.module_from_spec(spec);spec.loader.exec_module(runner)
class Parsing(unittest.TestCase):
    def setUp(self):
        self.m=runner.manifest();self.name='e16-t2';self.seed=1
        self.good='CPU15_CONF_BEGIN seed=1 width=6 entries=16 threshold=2\n'+(
            'CPU15_CONF_PASS cycles=13612 checks=58370 records=326 loads=52 stores=52 trains=48 '
            'predictions=25 uses=25 replays=1 mismatches=1 replacements=2 saturations=16 domains=2 '
            'disabled=4 flushes=6 confidence_mask=15 hits=4355 misses=1179 ineligible=2874 eligible=2660\n')
    def reject(self,text,name=None):
        with self.assertRaises(ValueError):runner.outcome(text,name or self.name,self.seed,self.m)
    def test_complete(self):
        self.assertEqual(runner.outcome(self.good,self.name,self.seed,self.m)['loads'],52)
    def test_missing_duplicated_or_wrong_envelope(self):
        for text in (self.good.split('\n',1)[1],self.good+self.good,self.good.replace('seed=1','seed=42'),
            self.good.replace('entries=16','entries=4'),self.good.replace('threshold=2','threshold=3'),
            '\n'.join(reversed(self.good.strip().splitlines()))):
            with self.subTest(text=text):self.reject(text)
    def test_incomplete_mechanism_and_count(self):
        for old,new in [('records=326','records=325'),('loads=52','loads=51'),('stores=52','stores=0'),('trains=48','trains=49'),
            ('replays=1','replays=0'),('mismatches=1','mismatches=0'),('replacements=2','replacements=1'),
            ('domains=2','domains=0'),('disabled=4','disabled=0'),('flushes=6','flushes=0'),
            ('confidence_mask=15','confidence_mask=7'),('predictions=25','predictions=0'),
            ('uses=25','uses=24'),('hits=4355','hits=0'),('misses=1179','misses=0'),
            ('eligible=2660','eligible=0'),('ineligible=2874','ineligible=0')]:
            with self.subTest(old=old):self.reject(self.good.replace(old,new))
    def test_conflicting_or_malformed_fields(self):
        for text in (self.good.replace('cycles=13612','cycles=1 cycles=13612'),
            self.good.replace('loads=52','loads=-52'),self.good.replace('loads=52','loads=52junk'),
            self.good+'%Fatal: unrelated\n',self.good+'runtime error: failed\n',
            self.good.replace(' loads=52','')):
            with self.subTest(text=text):self.reject(text)
    def test_exact_mutation_checker(self):
        prefix=self.good.splitlines()[0]+'\n'
        fatal='[1200] %Fatal: cores/cpu15/verification/confidence/cpu15_confidence_tb.sv:112: Assertion failed in TOP.cpu15_confidence_tb.check: CPU15_CONF_CONFIDENCE cycle=120 counter differs\n'
        stop='%Error: cores/cpu15/verification/confidence/cpu15_confidence_tb.sv:112: Verilog $stop\n'
        text=prefix+fatal+stop
        self.assertEqual(runner.outcome(text,'wrap-negative',1,self.m)['fatal_id'],'CPU15_CONF_CONFIDENCE')
        native_text=prefix+fatal.replace('cores/cpu15/verification/confidence/','')+stop
        self.assertEqual(runner.outcome(native_text,'wrap-negative',1,self.m),runner.outcome(text,'wrap-negative',1,self.m))
        for bad in (text.replace('CPU15_CONF_CONFIDENCE','CPU15_PRODUCTION_ASSERT'),text+self.good,
            text+fatal,text.replace('112: Verilog','113: Verilog'),text+'%Fatal: unrelated\n',fatal+stop,
            native_text.replace('%Fatal: cpu15_confidence_tb.sv','%Fatal: other_tb.sv'),
            native_text.replace('%Error: cores/cpu15/verification/confidence/','%Error: ')):
            with self.subTest(bad=bad):self.reject(bad,'wrap-negative')
if __name__=='__main__':unittest.main()
