"""Check the independently buildable SystemVerilog source sets, including supplements."""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def require(test, why):
    if not test:
        raise SystemExit(why)


def local(base, entry):
    path = Path(entry)
    if path.parts[:1] == ('cores',):
        path = ROOT / path
    else:
        path = base / path
    require(path.is_file() and path.resolve() == path and path.is_relative_to(base),
            f"{base.name} missing or nonlocal input {entry}")
    return path


def cumulative(base):
    name = base.name
    listed = (base / 'sync/rtl.f').read_text().splitlines()
    rtl = [local(base, line) for line in listed]
    require(rtl and len({x.name for x in rtl}) == len(rtl), f"{name} duplicate RTL")
    require(all(x.suffix == '.sv' and (x.is_relative_to(base/'rtl') or
                x.is_relative_to(base/'sync/rtl')) for x in rtl), f"{name} non-RTL input")
    require(set((base / 'sync/rtl').rglob('*.sv')) <= set(rtl), f"{name} unlisted overlay")
    tb = local(base, f"sync/tb/{name}_sync_tb.sv")
    for design in (rtl[-1], tb, local(base, 'sync/tb/handoff.sv')):
        require(re.search(rf'\bmodule\s+{design.stem}\b', design.read_text()),
                f"{name} invalid module in {design}")
    require(rtl[-1].name == name + '_sync.sv', f"{name} incorrect top")
    for path in rtl + list((base/'sync/tb').glob('*sv*')):
        for include in re.findall(r'`include\s+"([^"]+)"', path.read_text()):
            local(base, include)
    for path in base.glob('*.f'):
        for line in path.read_text().splitlines():
            local(base, line)
    print(f'{name} {len(rtl)} cumulative RTL inputs, local kernel and handoff benches')


def check(n):
    base = ROOT / 'cores' / f'cpu{n:02}'
    verify = base / 'verification'
    tops = dict(re.findall(r'^(\w+)_TOP := (\w+)$', (base / 'tops.mk').read_text(), re.M))
    lists = {}
    for path in base.glob('*.f'):
        sources = [local(base, entry) for entry in path.read_text().splitlines()]
        require(sources and len(set(sources)) == len(sources), f"Empty or repeated entries in {path}")
        require(all(s.suffix == '.sv' for s in sources), f"Unexpected input in {path}")
        lists[path.stem] = [str(s.relative_to(ROOT)) for s in sources]
        if path.stem == 'rtl':
            require(all((s.parent == base / 'rtl' or (n in (15, 17, 18, 19, 22, 23) and s.is_relative_to(base / 'rtl'))) for s in sources), f"Non-RTL input in {path}")
        if path.stem in ('rtl', 'fast', 'uvm'):
            top = tops[path.stem.upper()]
            require(sum(bool(re.search(rf'\bmodule\s+{top}\b', s.read_text())) for s in sources) == 1,
                    f"{path} must define {top} exactly once")
    if n == 21:
        for tier in ("kernel", "mesh", "policy", "stress", "mix", "platform"):
            path = (base / "graduation/rtl.f" if tier == "platform"
                    else verify / "wave3" / (tier + ".f"))
            paths = [local(base, line) for line in path.read_text().splitlines()]
            require(paths and len(set(paths)) == len(paths) and all(p.suffix == ".sv" for p in paths),
                    f"Invalid Wave 3 inputs in {path}")
            lists[tier] = [str(p.relative_to(ROOT)) for p in paths]
    require({'rtl', 'fast', 'uvm'} <= lists.keys(), f"Missing file lists for {base.name}")
    if n in (15, 16, 17, 18, 19, 20, 21, 22, 23):
        # These builds use the file lists directly. Do not interpret the
        # preserved historical CPU15 reproduction archives as build inputs.
        for tier, paths in lists.items():
            if n == 23:
                rtl = [p for p in paths if p.startswith("cores/cpu23/rtl/")]
                require(rtl and [p for p in lists["rtl"] if p in rtl] == rtl,
                        f"Unexpected or unordered CPU23 RTL subset {tier}")
                if tier in ("uvm", "fast"):
                    require(paths[:len(lists["io"])] == lists["io"], f"{tier} missing IOMMU RTL")
            elif n == 22:
                if tier in ('fast', 'uvm'):
                    require(paths[:len(lists['unit'])] == lists['unit'], f"{tier} missing exact NUMA fabric")
                else:
                    require(tier in ('cpu', 'dram', 'unit', 'rtl') and
                            [p for p in lists['rtl'] if p in paths] == paths,
                            f"Unexpected or unordered CPU22 RTL subset {tier}")
            elif n == 21 and tier == "policy":
                require(paths[:3] == [lists['rtl'][i] for i in (0, 2, 3)], "wrong CPU21 scheduler inputs")
            elif paths[:len(lists['rtl'])] != lists['rtl']:
                raise SystemExit(f"{base.name} {tier} must start with the exact RTL list")
            for path in paths:
                text = (ROOT / path).read_text()
                for target in re.findall(r'`include\s+"([^"]+)"', text):
                    if target != 'uvm_macros.svh':
                        local(base, target)
                for owner, role in re.findall(r'\b(cpu\d+)_(core|soc|smp)\b', text):
                    controller = (n == 22 and owner == 'cpu21' and role == 'core'
                                  and 'cores/cpu22/rtl/cpu21_core.sv' in paths)
                    if n == 23 and role == 'core' and owner in ('cpu21', 'cpu22'):
                        controller = f'cores/cpu23/rtl/{owner}_core.sv' in paths
                    require(owner == base.name or controller, f"Cross-stage top {owner} in {path}")
        print(f"{base.name}  {len(lists['rtl']):2} RTL files  {len(lists['uvm']):2} UVM build inputs")
        return
    compatibility = ('verification/inherited/adapters', 'verification/inherited/width')
    for folder in ['rtl', 'tb', 'verification/uvm', *compatibility, 'verification/formal']:
        for src in (base / folder).rglob('*.sv*'):
            if src.suffix not in ('.sv', '.svh'):
                continue
            text = src.read_text()
            for target in re.findall(r'`include\s+"([^"]+)"', text):
                if target != 'uvm_macros.svh':
                    local(base, target)
            for target in re.findall(r'"((?:cores/cpu\d+|shared)/[^"]*)"', text):
                require(target.startswith(f'cores/{base.name}/'), f"{src} references {target}")
            for owner, top in re.findall(r'\b(cpu\d+)_(core|soc|smp)\b', text):
                adapter = (n == 14 and owner == 'cpu13' and folder in compatibility and
                           (top == 'core' or (top == 'smp' and folder == compatibility[0])))
                require(owner == base.name or adapter, f"Cross-stage top {owner} in {src}")
    manifests = [*verify.glob('*sources.json'), verify / 'inherited/sources.json',
                 verify / 'inherited/width/sources.json', verify / 'formal/cases.json']
    for manifest in manifests:
        if manifest.exists():
            for path in re.findall(r'"([^"]+\.svh?)"', manifest.read_text()):
                local(base, path)
    if n >= 5:
        data = json.loads((verify / ('wave3-sources.json' if n == 14 else 'sources.json')).read_text())
        rtl = data['lint'][0] if n == 14 else dict(top=data['lint_top'], sources=data['rtl'])
        for name, tier in [('rtl', rtl), ('fast', data['tiers']['core' if n == 14 else 'fast']),
                           ('uvm', data['tiers']['uvm'])]:
            require(tier['sources'] == lists[name] and tier['top'] == tops[name.upper()],
                    f"{base.name} {name} differs from the root regression")
        if n == 14:
            adapter = verify / 'inherited/adapters/cpu13_core.sv'
            require(re.search(r'\bcpu14_qualified_core\s*#', adapter.read_text()),
                    'CPU14 architectural adapter must instantiate the local six-lane core')
            smp = verify / 'inherited/adapters/cpu13_smp.sv'
            require(re.search(r'\bmodule\s+cpu13_smp\b', smp.read_text()) and
                    re.search(r'\bcpu13_core\s*#', smp.read_text()),
                    'CPU14 verification SMP must use the local adapter')
            inherited = json.loads((verify / 'inherited/sources.json').read_text())
            require(inherited['tiers']['uvm']['sources'] == lists['fullcore-uvm'],
                    "CPU14 full-core UVM list differs from the inherited contract")
            width = json.loads((verify / 'inherited/width/sources.json').read_text())['tiers']['uvm']
            require(width['sources'] == lists['width-uvm'] and width['top'] == 'cpu14_inherited_width_top',
                    'CPU14 width supplement differs from the local file list or top')
    print(f"{base.name}  {len(lists['rtl']):2} RTL files  {len(lists['uvm']):2} UVM build inputs")


if __name__ == '__main__':
    for number in range(1, 24):
        check(number)

    for number in range(24, 27):
        cumulative(ROOT / "cores" / f"cpu{number}")

    stage = ROOT / "cores/cpu27"
    sources = [local(stage, f) for name in ('rtl', 'extension')
               for f in (stage / (name + '.f')).read_text().splitlines()]
    require(set(sources) == set((stage/'rtl').rglob('*.sv')) and
            len(set(sources)) == len(sources), "CPU27 local source mismatch")
    require(not any('cpu25_' in f.name for f in sources), "CPU27 monolithic profile")
    for filename in ('window.f',):
        for entry in (stage / filename).read_text().splitlines():
            require(local(stage, entry) in sources, "CPU27 window overlay")
    for src in sources + list((stage/'tb').glob('*sv*')):
        for inc in re.findall(r'`include\s+"([^"]+)"', src.read_text()):
            if inc != 'uvm_macros.svh':
                local(stage, inc)
    print(f'cpu27 {len(sources)} local RTL inputs, monolithic system and wide backend')
