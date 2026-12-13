"""Exercise the independent replay checks against damaged evidence."""
import copy
import json
import os
import unittest
from run import ARCHIVE, STAGE, summarize


class Archive(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        os.chdir(STAGE)
        cls.good = json.loads(ARCHIVE.read_text())

    def reject(self, change):
        record = copy.deepcopy(self.good)
        change(record)
        with self.assertRaises(ValueError):
            summarize(record)

    def test_source(self):
        self.reject(lambda x: x["source_hashes"].pop("cores/cpu17/rtl/cpu17_core.sv"))

    def test_native(self):
        self.reject(lambda x: x["native_cross"].popitem())

    def test_grant(self):
        self.reject(lambda x: x["service"].pop(1))

    def test_reset(self):
        self.reject(lambda x: x["reset"].pop(9))

    def test_false_pass(self):
        self.reject(lambda x: x["failures"].update(fetch="CPU17_SERVICE_PASS"))

    def test_order(self):
        self.reject(lambda x: x["programs"].reverse())

    def test_missing_sibling(self):
        def drop(record):
            record["programs"][0] = record["programs"][0].replace("retired=114,114", "retired=114,0")
        self.reject(drop)


if __name__ == "__main__":
    unittest.main()
