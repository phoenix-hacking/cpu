"""Fail if individual G001 checks accept damaged evidence."""
from copy import deepcopy
import unittest

from validate import RAW, read, validate


class Archive(unittest.TestCase):
    def test_damage(self):
        good = read(RAW)
        validate(good)
        for path, value in [
                (('boots', 0, 'harts', 0, 'u'), 1),
                (('boots', 1, 'harts', 1, 'primary'), 0),
                (('boots', 1, 'harts', 0, 'entry_cycle'), 1),
                (('boots', 1, 'harts', 0, 'stores'), 3),
                (('boots', 0, 'memory', 'responses'), 0),
                (('boots', 1, 'trace_sha256'), good['boots'][0]['trace_sha256']),
                (('artifacts', 'cpu17.hex'), 'f'*64),
                (('architectural', 'diff-17-7', 'negatives', '4'), 'G17_ARCH_REGISTER'),
                (('architectural', 'diff-42-0', 'harts', 0, 'records'), 3),
                (('inherited', '42', 4, 'n'), 8),
                (('inherited', '1', 2, 'stores'), 0),
                (('source_hashes',), {})]:
            with self.subTest(path=path):
                changed = deepcopy(good)
                target = changed
                for k in path[:-1]:
                    target = target[k]
                target[path[-1]] = value
                with self.assertRaises(ValueError):
                    validate(changed)


if __name__ == '__main__':
    unittest.main()
