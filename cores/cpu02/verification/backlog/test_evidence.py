"""Reject incomplete or misleading forwarding evidence without touching RTL."""
import importlib.util
import json
from pathlib import Path
import tempfile
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('forwarding_backlog', HERE / 'run.py')
campaign = importlib.util.module_from_spec(spec)
spec.loader.exec_module(campaign)


def rejects(function, *args):
    try:
        function(*args)
    except ValueError:
        return
    raise AssertionError('damaged evidence was accepted')


def main():
    positive = (HERE / 'logs/baseline.log').read_text()
    assert len(campaign.parse_positive(positive)) == 32
    line = next(x for x in positive.splitlines() if x.startswith('CPU02_FORWARD_CELL'))
    changes = [positive.replace(line + '\n', '', 1), positive + line + '\n',
               positive.replace(line, line.replace('retirements=1', 'retirements=0'), 1),
               positive.replace('CPU02_FORWARD_MATRIX_PASS', 'INCOMPLETE'),
               positive + '\n%Error: unrelated simulator error\n',
               positive.replace(line, line.replace('value=0000000b', 'value=0000000a'), 1)]
    for changed in changes:
        assert changed != positive
        rejects(campaign.parse_positive, changed)
    negative = (HERE / 'logs/older_wb_rs1.log').read_text()
    campaign.check_negative(negative)
    for changed in [negative.replace('CPU02_FORWARD_PRIORITY:', 'UNRELATED_TIMEOUT:'),
                    negative + '\nCPU02_FORWARD_MATRIX_PASS\n', negative + '\n%Error: second failure\n',
                    negative + '\n%Fatal: unrelated unformatted failure\n']:
        rejects(campaign.check_negative, changed)
    original = campaign.CORE.read_text()
    rejects(campaign.proof_text, original.replace('ex_q.rs1_value', 'ex_q.unreviewed_field'))
    rejects(campaign.proof_text, original.replace('  assign mem_complete =',
                                               '  assign mem_complete = 0;\n  assign mem_complete =', 1))
    record = json.loads(campaign.REPORT.read_text())
    with tempfile.TemporaryDirectory(prefix='cpu02-evidence-control-') as directory:
        fixture = Path(directory) / 'results.json'
        stale = json.loads(json.dumps(record))
        stale['source_hashes'][next(iter(stale['source_hashes']))] = '0' * 64
        fixture.write_text(json.dumps(stale))
        with patch.object(campaign, 'REPORT', fixture):
            rejects(campaign.check)
        incomplete = json.loads(json.dumps(record))
        incomplete['proofs'].pop()
        fixture.write_text(json.dumps(incomplete))
        with patch.object(campaign, 'REPORT', fixture):
            rejects(campaign.check)
    print('PASS CPU02 evidence controls: 14 malformed, incomplete, stale, or unrelated-failure records rejected')


if __name__ == '__main__':
    main()
