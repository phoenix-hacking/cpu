"""CPU16 register banks, vector memory, coherent peer and contention evidence."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import resource
import subprocess

HERE = Path(__file__).resolve().parent
STAGE = HERE.parents[1]
ROOT = STAGE.parents[1]
OBJ = STAGE / 'obj_dir'
BUILDS = {
    'banks': ('banks', 'rtl.f', 'banks/banks.mk', (1, 42)),
    'memory-cross': ('memory_cross', 'rtl.f', 'memory/cross.mk', (42,)),
    'peer-4': ('peer', 'ooo.f', 'memory/tests.mk', (42,)),
    'peer-6': ('peer', 'ooo.f', 'memory/tests.mk', (42,)),
    'pressure': ('pressure', 'ooo.f', 'memory/pressure.mk', (1, 42)),
}
SUITES = {'traffic': ('memory-cross', 'peer-4', 'peer-6'), 'pressure': ('pressure',), 'banks': ('banks',)}
NEGATIVES = {
    'banks': {'DROP_BYTE': 'CPU16_BANKS_BYTES', 'BAD_ROW': 'CPU16_BANKS_ROW',
              'SKIP_RETRY': 'CPU16_BANKS_RETRY', 'BAD_INPUT': 'CPU16_BANKS_OPERAND',
              'LATE_WRITE': 'CPU16_BANKS_HELD_WRITE'},
    'memory-cross': {'WRONG_TAG': 'CPU16_MEMORY_REPLY', 'CORRUPT_BYTE': 'CPU16_MEMORY_PEER_STORE',
                     'IGNORE_FF': 'CPU16_MEMORY_EXCESS'},
    'peer-4': {'DROP_PROBE': 'CPU16_PEER_STALE_SCALAR', 'CORRUPT_STORE': 'CPU16_PEER_AFTER',
               'STALE_READ': 'CPU16_PEER_PAYLOAD'},
    'pressure': {'STARVE_PROBE': 'CPU16_PRESSURE_STARVED client=3',
                 'STARVE_WALK': 'CPU16_PRESSURE_STARVED client=2',
                 'STARVE_VECTOR': 'CPU16_PRESSURE_STARVED client=1',
                 'BAD_RESULT': 'CPU16_PRESSURE_RESULT'},
}
MODES = ('unit', 'forward', 'reverse', 'zero', 'forward-overlap', 'reverse-overlap',
         'unordered', 'unordered-alias', 'unordered-overlap', 'ordered',
         'ordered-alias', 'ordered-overlap', 'first-fault')
PEER_MODES = (0, 1, 2, 3, 6, 7, 9, 10, 4, 5)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sources(name):
    top, filelist, _, _ = BUILDS[name]
    return {filelist, *(STAGE / filelist).read_text().splitlines(), f'tb/cpu16_{top}_tb.sv'}


def inputs(suite):
    files = {Path(__file__).resolve()}
    for name in SUITES[suite]:
        files.update(STAGE / path for path in sources(name))
        files.add(HERE.parent / BUILDS[name][2])
    return {str(path.relative_to(ROOT)): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in sorted(files)}


def checked_logs(name):
    top, filelist, makefile, seeds = BUILDS[name]
    folder = OBJ / name
    module = f'cpu16_{top}_tb'
    manifest = (folder / f'V{module}__verFiles.dat').read_text().splitlines()
    command = next(line[3:-1].split() for line in manifest if line.startswith('C "'))
    expected = {'--assert', '--timing', module, filelist}
    if name.startswith('peer-'):
        expected.add(f'-GWIDTH={name[-1]}')
    require(expected <= set(command) and '-DSYNTHESIS' not in command, f'Build mismatch {name}')
    stamps = {}
    for line in manifest:
        if line.startswith('S '):
            fields = line.split(maxsplit=7)
            stamps[line.split('"')[-2]] = int(fields[1]), int(fields[5])*10**9 + int(fields[6])
    for path in sources(name):
        stat = (STAGE / path).stat()
        require(stamps.get(path) == (stat.st_size, stat.st_mtime_ns), f'Rebuild {name} for {path}')
    built = (folder / 'sim').stat().st_mtime_ns
    require(built >= (HERE.parent / makefile).stat().st_mtime_ns, f'Outdated recipe {name}')
    for seed in seeds:
        path = folder / f'seed-{seed}.log'
        require(path.stat().st_mtime_ns >= built, f'Rerun {name} seed {seed}')
        text = path.read_text()
        require(text.count('Verilog $finish') == 1 and '%Fatal' not in text and '%Error' not in text,
                f'Incomplete run {path}')
        lines = [line for line in text.splitlines() if line.startswith('CPU16_')]
        if name == 'memory-cross':
            for i, line in enumerate(lines[:-1]):
                key, sep, bitmap = line.rpartition(' hits=')
                require(sep and re.fullmatch('[a-f0-9]{128}', bitmap), 'Malformed memory bitmap')
                lines[i] = key + sep + (bitmap.lstrip('0') or '0')
        yield f'{name}/s{seed}', lines


def controls(suite):
    return {f'{name}/{flag}': marker for name in SUITES[suite]
            for flag, marker in NEGATIVES.get(name, {}).items()}


def challenge(suite):
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    evidence = {}
    for key, marker in controls(suite).items():
        name, flag = key.split('/')
        run = subprocess.run([OBJ / name / 'sim', '+SEED=42', f'+{flag}'], cwd=STAGE,
                             text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                             timeout=180)
        first = next((line for line in run.stdout.splitlines()
                      if '%Fatal' in line or '%Error' in line), '')
        require(run.returncode != 0 and '%Fatal' in first and f': {marker}' in first
                and '_PASS ' not in run.stdout, f'Unexpected control result {key}: {first}')
        evidence[key] = first
    return evidence


def cross(lines, cells):
    # Bit positions are assigned by the SV checker only after complete readback.
    require(len(lines) == 401, 'Memory group count')
    row = 0
    for bits in (8, 16, 32, 64):
        for fields in range(1, 9):
            for k, mode in enumerate(MODES):
                if fields == 1 and k in (4, 5, 8, 11):
                    continue
                expected = 64*fields if k == 12 else 48
                prefix = f'CPU16_CROSS_CELL sew={bits} fields={fields} shape={k} hits='
                require(lines[row] == prefix + format((1 << expected)-1, 'x'),
                        f'Missing memory cross {bits}/{fields}/{mode}')
                cells[f'unit/e{bits}/nf{fields}/{mode}'] = expected
                row += 1
    require(lines[-1] == 'CPU16_CROSS_PASS seed=42 cases=26880 beats=283392 collisions=141696 '
            'overlap=6720 line=13696 page=5696 traps=1152 trims=4608 suppressed=3456 '
            'digest=4907c1c46aff6fa5', 'Memory totals or data signature')


def peer_cases():
    for delay in (8, 16, 32):
        yield 0, 2, 0, 1, delay
    for k in range(10):
        for n in (1, 2):
            for mask in (0, 1):
                for page in (0, 1):
                    if n == 1 and (k >= 8 or (k == 3 and page)):
                        continue
                    yield k, n, mask, page, 0


def peer(width, lines, cells):
    require(len(lines) == 74, 'Peer case count')
    words = walks = cycles = 0
    for line, (k, n, mask, page, delay) in zip(lines[:-1], peer_cases(), strict=True):
        count = n*(4-mask)
        replay = int(delay != 0)
        prefix = (f'CPU16_PEER_CELL shape={k} fields={n} mask={mask} page={page} '
                  f'delay={delay} words={count} walks=')
        match = re.fullmatch(prefix + rf'([1-9]\d*) snoop_replays={replay} drained=([01]) '
                             r'gap=([1-9]\d*) cycles=([1-9]\d*)', line)
        require(match, f'Peer measurements {width}: {line}')
        walk, drained, gap, elapsed = map(int, match.groups())
        require((not delay or drained) and gap <= 513 and elapsed <= 5001 and walk % 3 == 0,
                'Peer progress or drain')
        words += count
        walks += walk
        cycles += elapsed
        key = (f'w{width}/delay{delay}' if delay else
               f'w{width}/{MODES[PEER_MODES[k]]}/nf{n}/mask{mask}/page{page}')
        cells[key] = 1
    require(words == 409 and lines[-1] == f'CPU16_PEER_PASS width={width} seed=42 cases=73 '
            f'pressure=3 words={words} probes={words} walks={walks} cycles={cycles}', 'Peer totals')


def pressure(seed, lines, cells):
    require(len(lines) == 6*13+1 and lines[-1] ==
            f'CPU16_PRESSURE_PASS seed={seed} layouts=2 periods=3 arbitration_states=128',
            'Pressure inventory or arbiter relation')
    cells[f's{seed}/arbiter'] = 128
    hits = [0]*8
    for i in range(6):
        layout, step = divmod(i, 3)
        period = step+1
        row = 13*i
        name = f's{seed}/layout{layout}/period{period}'
        match = re.fullmatch(rf'CPU16_PRESSURE_CELL seed={seed} layout={layout} period={period} '
                             r'cycles=(\d+) scalar=96 vector=32 stores=32 outputs=4 walks=(\d+) '
                             r'probes=(\d+) high=(\d+) overlap=(\d+) gap=(\d+)', lines[row])
        require(match, f'Invalid handoff {name}')
        elapsed, walks, probes, high, overlap, gap = map(int, match.groups())
        require(0 < overlap <= high <= elapsed <= 40000 and 0 < gap <= 2048 and walks and probes,
                f'No concurrent pressure or progress {name}')
        cells[f'{name}/overlap'] = overlap
        grants = 0
        for client in range(4):
            result = re.fullmatch(rf'CPU16_SERVICE_CELL client={client} grants=(\d+) worst=(\d+)',
                                  lines[row+1+client])
            require(result, 'Service inventory')
            served, worst = map(int, result.groups())
            require(served > 0 and 0 < worst <= 4*period, 'Service bound')
            if client == 2:
                require(served == 3*walks, 'Walker accounting')
            if client == 3:
                require(served == probes, 'Probe accounting')
            grants += served
            cells[f'{name}/client{client}'] = served
        require(grants <= (elapsed+period-1)//period, 'Overbooked shared port')
        contested = 0
        for index in range(8):
            result = re.fullmatch(rf'CPU16_ARBITRATION_CELL bin={index} hits=(\d+)', lines[row+5+index])
            require(result, 'Arbitration inventory')
            hits[index] += int(result[1])
            contested += int(result[1])
        require(contested <= 2*(3*walks+probes), 'Unaccounted competing grant')
    # A loss is sampled when a competitor actually wins while a demand
    # request waits. Require every intersection for each independent seed.
    for i, count in enumerate(hits):
        require(count > 0, f'Unhit arbitration cell {i} for seed {seed}')
        source = 'vector' if i & 4 else 'scalar'
        occupancy = 'full' if i & 2 else 'empty'
        competitor = 'probe' if i & 1 else 'ptw'
        cells[f's{seed}/{source}/{occupancy}/{competitor}'] = count


def banks(seed, lines, cells):
    require(len(lines) == 10, 'Bank inventory')
    cohort = set()
    designs = set()
    for line in lines[:-1]:
        match = re.fullmatch(
            rf'CPU16_BANKS_CELL seed={seed} lanes=([124]) banks=([124]) groups=80 cases=1280 '
            r'beats=(\d+) splits=(\d+) blocked=(\d+) merged=(\d+) reads=(\d+) peak=(\d+) '
            r'writes=(\d+) holds=(\d+) digest=([0-9a-f]{16})', line)
        require(match, f'Bank geometry {seed}: {line}')
        lanes, ports, beats, splits, blocked, merged, reads, peak, writes, holds = map(
            int, match.groups()[:-1])
        key = f's{seed}/lanes{lanes}/banks{ports}'
        require(key not in designs, 'Duplicate bank geometry')
        designs.add(key)
        require(0 < writes <= lanes*beats and 0 < reads <= 2*beats*lanes and
                2 <= peak <= 2*lanes and 0 < holds <= 3*1280, 'Bank activity')
        require(0 <= merged < writes and (merged > 0) == (lanes > 1), 'Bank merging')
        require(splits <= beats and (splits > 0) == (lanes > ports) and
                blocked == max(lanes-ports, 0), 'Bank conflicts')
        cohort.add((writes, holds, match[11]))
        cells[key+'/trials'] = 1280
        cells[key+'/writes'] = writes
        cells[key+'/peak_reads'] = peak
        if lanes > 1:
            cells[key+'/merged'] = merged
        if lanes > ports:
            cells[key+'/splits'] = splits
    require(len(cohort) == 1, 'Inconsistent results across bank geometries')
    _, _, digest = cohort.pop()
    require(lines[-1] == f'CPU16_BANKS_PASS configurations=9 digest={digest}', 'Bank signature')


def decode(suite, runs):
    expected = {f'{name}/s{seed}' for name in SUITES[suite] for seed in BUILDS[name][3]}
    require(set(runs) == expected, 'Run inventory')
    cells = {}
    if suite == 'traffic':
        cross(runs['memory-cross/s42'], cells)
        for width in (4, 6):
            peer(width, runs[f'peer-{width}/s42'], cells)
    else:
        check = pressure if suite == 'pressure' else banks
        for seed in (1, 42):
            check(seed, runs[f'{suite}/s{seed}'], cells)
    return cells


def validate(suite, data):
    require(data['suite'] == suite and data['source_hashes'] == inputs(suite)
            and data['status'] == 'pass' and data['simulator'].startswith('Verilator 5.054 '),
            f'Stale {suite} evidence or incorrect tool')
    cells = decode(suite, data['runs'])
    require(data['cells'] == cells and data['unhit'] == [] and data['defined'] == len(cells),
            'Incorrect coverage record')
    require(set(data['controls']) == set(controls(suite)), 'Negative control inventory')
    for key, marker in controls(suite).items():
        line = data['controls'][key]
        require('%Fatal' in line and re.search(r': ' + re.escape(marker) + r'( |$)', line),
                f'Wrong first checker {key}')


def archive(suite):
    if suite == 'banks':
        return HERE.parent / 'banks/results.json'
    return HERE / f'{suite}.json'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'record', 'validate'))
    parser.add_argument('--suite', choices=SUITES)
    parser.add_argument('--jobs', type=int, default=2)
    parser.add_argument('--verilator', default='verilator')
    args = parser.parse_args()
    for suite in ([args.suite] if args.suite else SUITES):
        if args.action == 'run':
            for name in SUITES[suite]:
                makefile = BUILDS[name][2]
                cmd = ['make', '-f', f'verification/{makefile}',
                       f'VERILATOR={args.verilator}', f'JOBS={args.jobs}']
                if name.startswith('peer-'):
                    cmd += ['peer', f'WIDTH={name[-1]}']
                else:
                    cmd.append('cross' if name == 'memory-cross' else name)
                subprocess.run(cmd, cwd=STAGE, check=True)
        path = archive(suite)
        if args.action == 'validate':
            data = json.loads(path.read_text())
        else:
            runs = dict(item for name in SUITES[suite] for item in checked_logs(name))
            cells = decode(suite, runs)
            data = dict(status='pass', suite=suite, source_hashes=inputs(suite),
                        simulator=subprocess.check_output([args.verilator, '--version'], text=True).strip(),
                        runs=runs, cells=cells, unhit=[], defined=len(cells), controls=challenge(suite))
        validate(suite, data)
        if args.action != 'validate':
            path.write_text(json.dumps(data, indent=2, sort_keys=True)+'\n')
        print(f"CPU16 {suite} verified {data['defined']} coverage groups, "
              f"{len(data['controls'])} negative controls")


if __name__ == '__main__':
    main()
