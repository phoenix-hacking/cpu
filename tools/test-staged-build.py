#!/usr/bin/env python3
"""Ensure the bounded-memory host profile retains separate native/link phases."""
from pathlib import Path
import unittest
import advanced

class StagedBuild(unittest.TestCase):
    def test_previous_stages_keep_native_binary(self):
        for cpu in range(5,11):self.assertEqual(advanced.generation_options(cpu),['--binary'])
    def test_cpu11_and_cpu12_generate_without_building(self):
        for cpu in (11,12):
            options=advanced.generation_options(cpu)
            for required in ('--cc','--exe','--main','--output-split-cfuncs','500'):self.assertIn(required,options)
            self.assertNotIn('--binary',options);self.assertNotIn('--build',options)
    def test_link_uses_declared_top_directory_and_jobs(self):
        args=advanced.staged_link_command(Path('build/cpu12/unit'),'cpu12_unit_tb',1)
        self.assertEqual(args[:7],['make','-C','build/cpu12/unit','-f','Vcpu12_unit_tb.mk','-j','1'])
        self.assertIn('OPT_FAST=-O1',args);self.assertIn('OPT_SLOW=-O0',args)
        self.assertIn('CXXFLAGS=--param=ggc-min-expand=10 --param=ggc-min-heapsize=32768',args)
    def test_no_unbounded_parallelism(self):
        for jobs in (0,-1):
            with self.assertRaises(advanced.EvidenceError):advanced.staged_link_command(Path('build'),'cpu12_tb',jobs)
    def test_top_cannot_select_another_makefile(self):
        with self.assertRaises(advanced.EvidenceError):advanced.staged_link_command(Path('build'),'../other',1)

if __name__=='__main__':unittest.main()
