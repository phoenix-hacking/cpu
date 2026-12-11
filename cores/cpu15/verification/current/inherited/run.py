#!/usr/bin/env python3
"""Derive/check the preserved inherited obligation inventory; never execute RTL."""
from __future__ import annotations
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re

BASE = Path(__file__).resolve().parent
ROOT = BASE.parents[4]
LEGACY = 'cores/cpu14/verification/inherited/'
MANIFEST = LEGACY + 'sources.json'
SUMMARY = LEGACY + 'evidence/summary.json'
WIDTH_MANIFEST = LEGACY + 'width/sources.json'
WIDTH_SUMMARY = LEGACY + 'width/evidence/summary.json'
UNION = LEGACY + 'evidence/coverage-union.json'
CORE_ADAPTER = LEGACY + 'adapters/cpu13_core.sv'
BACKEND_ADAPTER = LEGACY + 'adapters/cpu13_backend.sv'
OUTPUT = BASE / 'inventory.json'
REVIEW = BASE / 'README.md'
REFERENCES = {
    'S1': MANIFEST,
    'S2': LEGACY + 'README.md',
    'S3': CORE_ADAPTER,
    'S4': BACKEND_ADAPTER,
    'S5': LEGACY + 'width/README.md',
    'S6': 'cores/cpu06/validation.md',
    'S7': 'cores/cpu06/tb/cpu06_program_pkg.sv',
    'S8': LEGACY + 'adapters/cpu13_smp_campaign.sv',
    'S9': LEGACY + 'adapters/cpu13_snoop_campaign.sv',
    'S10': LEGACY + 'adapters/cpu13_context_tb.sv',
    'S11': 'cores/cpu15/rtl/policy_integrated/cpu15_policy_core.sv',
    'S12': 'cores/cpu15/verification/policy-uvm/README.md',
    'S13': 'cores/cpu14/verification/qualification-contract.md',
    'S14': 'cores/cpu13/verification/contract.md',
    'S15': SUMMARY,
    'S16': UNION,
    'S17': LEGACY + 'adapters/cpu13_smp.sv',
    'S18': LEGACY + 'adapters/cpu13_smp_ref_pkg.sv',
    'S19': LEGACY + 'adapters/cpu13_base_uvm_pkg.sv',
}


def require(good, message):
    if not good:
        raise ValueError(message)


def read(name):
    return json.loads((ROOT / name).read_text())


def sha(name):
    return hashlib.sha256((ROOT / name).read_bytes()).hexdigest()


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(',', ':')).encode()


def negative(row):
    return bool(row.get('fatal_id') or row.get('standalone_fatal'))


def counts(rows):
    bad = sum(negative(row) for row in rows)
    return {'outcomes': len(rows), 'positive': len(rows) - bad, 'intentional_failure': bad}


def source_text(name):
    # This is a declaration/reference inventory, not an elaboration engine.
    text = (ROOT / name).read_text()
    return re.sub(r'//[^\n]*|/\*.*?\*/', '', text, flags=re.S)


def check_recorded_summary(summary, expected, manifest_name):
    require(summary['manifest_sha256'] == sha(manifest_name), 'Preserved summary manifest mismatch')
    recorded = summary['runs']
    require(len(recorded) == len(expected) and len({row['name'] for row in recorded}) == len(recorded),
            'Duplicate/missing preserved summary outcome')
    lookup = {row['name']: row for row in expected}
    require({row['name'] for row in recorded} == set(lookup), 'Preserved summary outcome membership changed')
    for row in recorded:
        wanted = 'expected_failure' if negative(lookup[row['name']]) else 'pass'
        require(row['result'] == wanted, 'Preserved summary result classification changed')
    return {'recorded_status': summary['status'], 'verification_closure': summary['verification_closure'],
            'recorded_outcomes': len(recorded), 'recorded_results': dict(sorted(Counter(
                row['result'] for row in recorded).items())), 'build_groups': len(summary['builds'])}


def derive():
    manifest = read(MANIFEST)
    original = read(manifest['origin_manifest'])
    require(sha(manifest['origin_manifest']) == manifest['origin_sha256'], 'Preserved origin manifest changed')
    runs, controls = manifest['runs'], manifest['adapter_controls']
    require(len(runs) == manifest['canonical_outcomes'] == 2419 and len(controls) == 32 and
            len(manifest['tiers']) == 35, 'Changed declared inherited corpus')
    require(counts(runs) == {'outcomes': 2419, 'positive': 2290, 'intentional_failure': 129},
            'Changed canonical positive/negative classification')
    require(len({row['name'] for row in runs + controls}) == 2451 and all(negative(row) for row in controls),
            'Duplicate outcome or positive adapter control')
    origins = {row['name']: row for row in original['runs']}
    require(len(origins) == manifest['canonical_origin_outcomes'] == 751, 'Changed original outcome inventory')
    profile_names = {row['id']: row['name'] for row in manifest['profiles']}
    require(profile_names == {0: 'centralized', 1: 'banked', 2: 'clustered', 3: 'steered'}, 'Changed profiles')
    for row in runs:
        require(row['origin_contract'] == origins[row['origin_name']], 'Original outcome contract was edited')
    for name in origins:
        copies = [row for row in runs if row['origin_name'] == name]
        isolated = manifest['tiers'][origins[name]['tier']]['mapped_actual_path'] == 'unchanged_isolated_component'
        require(sorted(str(row['profile']) for row in copies) == (['None'] if isolated else ['0', '1', '2', '3']),
                'Original outcome lost its declared profile mapping')

    inputs = set(REFERENCES.values()) | {MANIFEST, SUMMARY, WIDTH_MANIFEST, WIDTH_SUMMARY, UNION,
        manifest['origin_manifest'], LEGACY + 'adapters/mapping.json',
        'cores/cpu15/rtl/policy_integrated/cpu15_policy_backend.sv',
        Path(__file__).relative_to(ROOT).as_posix()}
    rows = []
    for name, tier in sorted(manifest['tiers'].items()):
        selected = [row for row in runs if row['tier'] == name]
        extra = [row for row in controls if row['tier'] == name]
        inputs.update(tier['sources'])
        top_sources = [path for path in tier['sources'] if re.search(
            r'\bmodule\s+' + re.escape(tier['top']) + r'\b', source_text(path))]
        require(len(top_sources) == 1, 'Missing or ambiguous declared top: ' + name)
        kind = tier['mapped_actual_path']
        if kind == 'qualified_core':
            adapter, actual, destination = CORE_ADAPTER, 'cpu14_qualified_core', 'cpu15_policy_core'
        elif kind == 'qualified_backend':
            adapter, actual, destination = BACKEND_ADAPTER, 'cpu14_qualified_backend', 'cpu15_policy_backend'
        else:
            require(kind == 'unchanged_isolated_component', 'Unknown inherited disposition')
            adapter = actual = destination = None
        if adapter:
            require(adapter in tier['sources'] and re.search(r'\b' + actual + r'\s*#\s*\(', source_text(adapter)),
                    'Declared qualified adapter does not reference its actual target')
        by_profile = {}
        for identity in [None, *profile_names]:
            selected_profile = [row for row in selected if row['profile'] == identity]
            controls_profile = [row for row in extra if row['profile'] == identity]
            if selected_profile or controls_profile:
                by_profile['isolated' if identity is None else profile_names[identity]] = {
                    'canonical': counts(selected_profile), 'adapter_controls': counts(controls_profile)}
        origin_rows = {row['origin_name']: row['origin_contract'] for row in selected}
        rows.append({'tier': name, 'original_outcomes': len(origin_rows), 'canonical': counts(selected),
            'adapter_controls': counts(extra), 'profiles': by_profile, 'top': tier['top'],
            'top_source': top_sources[0], 'declared_path': kind, 'processor_adapter': adapter,
            'actual_processor_module': actual, 'mapping_target': destination,
            'profile_instances': tier['profile_instances'], 'parameters': tier.get('parameters', {}),
            'build_group': tier['build_group'], 'compiled_source_count': len(tier['sources']),
            'adapter_sources': [path for path in tier['sources'] if '/inherited/adapters/' in path],
            'acceptance': {key: tier[key] for key in ('marker', 'exact', 'minimum') if key in tier},
            'original_contract_set_sha256': hashlib.sha256(canonical(origin_rows)).hexdigest(),
            'disposition': 'retain_isolated_scope_subject_to_applicability_review' if adapter is None else
                           'explicit_current_processor_mapping_and_execution_required'})

    width = read(WIDTH_MANIFEST)
    require(counts(width['runs']) == {'outcomes': 16, 'positive': 8, 'intentional_failure': 8},
            'Changed separate width supplement')
    for tier in width['tiers'].values():
        inputs.update(tier['sources'])
    summary, width_summary = read(SUMMARY), read(WIDTH_SUMMARY)
    boundary = check_recorded_summary(summary, runs + controls, MANIFEST)
    width_boundary = check_recorded_summary(width_summary, width['runs'], WIDTH_MANIFEST)
    retained_hashes = {}
    for record in (summary, width_summary):
        for build in record['builds'].values():
            for path, expected in build['inputs']['source_hashes'].items():
                require(path not in retained_hashes or retained_hashes[path] == expected,
                        'Conflicting preserved build source hash')
                retained_hashes[path] = expected
    inputs.update(retained_hashes)
    binding_differences = [path for path, expected in sorted(retained_hashes.items()) if sha(path) != expected]
    union = read(UNION)
    require(union['canonical_summary_sha256'] == sha(SUMMARY) and
            union['supplemental_summary_sha256'] == sha(WIDTH_SUMMARY), 'Unbound preserved coverage union')
    coverage = {name: {kind: {'canonical_hit': row[kind]['canonical_hit'],
        'supplemental_hit': row[kind]['supplemental_hit'], 'union_hit': row[kind]['hit'],
        'defined': row[kind]['defined']} for kind in ('ordinary', 'illegal', 'ignore')}
        for name, row in sorted(union['profiles'].items())}
    boundary.update({'review_scope': 'metadata_membership_origin_contracts_and_retained_source_bytes_only',
        'source_bindings_checked': len(retained_hashes), 'source_binding_differences': binding_differences,
        'full_archive_revalidated': False, 'native_execution_performed': False,
        'policy_core_execution_credit': 0, 'coverage_union_metadata': coverage})
    totals = {}
    for kind in ('qualified_core', 'qualified_backend', 'unchanged_isolated_component'):
        selected = [row for row in runs if manifest['tiers'][row['tier']]['mapped_actual_path'] == kind]
        extra = [row for row in controls if manifest['tiers'][row['tier']]['mapped_actual_path'] == kind]
        totals[kind] = {'original_outcomes': len({row['origin_name'] for row in selected}),
                        'canonical': counts(selected), 'adapter_controls': counts(extra)}
    software = [
        {'id': 'privileged_two_hart_smp', 'tiers': ['smp'], 'program': 'cpu06_program_pkg::load_image',
         'sources': [REFERENCES[key] for key in ('S6', 'S7', 'S8', 'S17', 'S18')],
         'behavior': 'Two coherent harts execute M/S/U software, Sv39 user mappings, shared AMOADD.D, delegated user ECALLs, one MSIP synchronization interrupt, and acknowledged remote SFENCE.VMA/FENCE.I after code/PTE updates.',
         'boundary': 'Highest preserved software level in this corpus; self-contained emitted instructions, not an operating-system or Linux boot. DMA requests are inactive.',
         'mapping_obligation': 'Map both real HART_ID 0/1 instances to the policy core, retain accepted-producer/durable-retirement observations and all 96 canonical plus 12 exact adapter-control outcomes.'},
        {'id': 'coherent_peer_replay', 'tiers': ['soc'], 'program': 'cpu13_snoop_campaign::load_snoop_image',
         'sources': [REFERENCES[key] for key in ('S9', 'S17', 'S18')],
         'behavior': 'A real peer store invalidates the reader line after two loads and dependent results; inclusive replay preserves the older divide and recomputes the affected descendants.',
         'boundary': 'Focused physical-memory two-hart workload with exactly zero traps and interrupts; no active DMA qualification.',
         'mapping_obligation': 'Retain both harts, actual coherent intervention, load/descendant owner checks, architectural final checks, 96 canonical outcomes and 12 exact durable controls.'},
        {'id': 'translated_instruction_context', 'tiers': ['context'], 'program': 'context_image / boot_code',
         'sources': [REFERENCES['S10']],
         'behavior': 'Real Sv39 tables, PMP and fetched CSR/fence code exercise remaps, aliases, context changes, executable permission changes and instruction-halfword faults.',
         'boundary': '224-cell declared program product: 128 context cells, 96 fault cells and 56 hot cases; not an operating-system image.',
         'mapping_obligation': 'Route the context fixture through the policy core while retaining its independent architectural model and original exact/minimum/negative gates.'},
        {'id': 'ordinary_architectural_programs', 'tiers': ['fast', 'inherited', 'uvm'],
         'program': 'program_image / scheduling_image / speculation_image',
         'sources': [LEGACY + 'adapters/cpu13_fullcore_tb.sv', REFERENCES['S19'],
                     LEGACY + 'adapters/cpu13_uvm_pkg.sv'],
         'behavior': 'Generated instruction programs cover architectural execution, dependency/recovery, memory speculation, virtual aliases and width/straddle/fault cases.',
         'boundary': 'A byte-backed uncached address is not UART/PLIC peripheral qualification; no compiled kernel boot is supplied by these fixtures.',
         'mapping_obligation': 'Keep original program selection, feature modes, seeds, independent oracles and all exact negative identities in an explicit current-top mapping.'},
    ]
    for item in software:
        inputs.update(item['sources'])
    for name in inputs:
        require(not Path(name).is_absolute() and '..' not in Path(name).parts and (ROOT / name).is_file(),
                'Unsafe/missing inventory input: ' + name)
    return {'schema_version': 1, 'cpu': 15, 'kind': 'inherited_obligation_inventory',
        'stage_graduation': 'open', 'executable_campaign': False, 'native_execution_credit': 0,
        'source_manifest': MANIFEST, 'source_references': REFERENCES,
        'totals': {'original_outcomes': 751, 'tiers': 35, 'canonical': counts(runs),
            'adapter_controls': counts(controls), 'combined': counts(runs + controls), 'by_path': totals},
        'delivery_profiles': manifest['profiles'], 'tiers': rows, 'preserved_evidence_boundary': boundary,
        'separate_width_supplement': {'manifest': WIDTH_MANIFEST, 'counts': counts(width['runs']),
            'top': width['tiers']['uvm']['top'], 'recorded_boundary': width_boundary,
            'disposition': 'separate_changed_core_mapping_and_execution_required; not included in 2451'},
        'software_platform_obligations': software,
        'scope_limits': [
            'CPU14 core/backend archive observations do not execute or qualify cpu15_policy_core/cpu15_policy_backend.',
            'The 195 unchanged isolated outcomes retain only their original component scope; exact reuse and CPU15 integration applicability require an explicit disposition.',
            'The current finite policy-UVM products remain separate; this inventory does not subtract presumed overlap without a one-to-one preserved-contract mapping.',
            'The source-derived obligations are not a thirteenth executable campaign or a new native/full-archive validation.',
            'SMP Linux remains unclaimed in the originating records; it is not an existing manifest workload or a new prerequisite introduced by this inventory.',
            'CPU14-specific backend, memory, reset and formal qualification outside this inherited corpus is not inventoried or granted CPU15 execution credit here.'
        ], 'input_hashes': {name: sha(name) for name in sorted(inputs)}}


def render(record):
    out = ['# CPU15 cumulative inherited obligation inventory', '',
        '**This is a read-only-derived obligation inventory, not an executable campaign or a graduation certificate.** '
        'It records the preserved CPU14 corpus and the mappings that must be made explicit for the policy core. '
        'No RTL is compiled or simulated, and no prior pass is relabeled as CPU15 execution. [S1] [S2]', '',
        '## Exact corpus boundary', '',
        'The 751 original CPU13 outcome contracts produce 2,419 canonical CPU14 outcomes: 2,290 positives and '
        '129 intentional failures. An additional 32 adapter controls bring the declared total to **2,451 outcomes '
        '(2,290 positive, 161 intentional failures)** across 35 tiers. An outcome is one declared native run; it can '
        'execute multiple instruction programs or cells. [S1] [S2]', '',
        '| Preserved processor path | Original contracts | Canonical outcomes | Positive | Intentional failures | Adapter controls |',
        '| --- | ---: | ---: | ---: | ---: | ---: |']
    for name, row in record['totals']['by_path'].items():
        c = row['canonical']
        out.append(f"| `{name}` | {row['original_outcomes']} | {c['outcomes']} | {c['positive']} | {c['intentional_failure']} | {row['adapter_controls']['outcomes']} |")
    out += ['', 'Each of centralized, banked, clustered and steered contains **556 canonical outcomes '
        '(532 positive, 24 intentional failures), plus eight adapter controls**. The 195 isolated outcomes '
        '(162 positive, 33 intentional failures) run once outside that profile replication. The manifest keeps '
        'each original program, feature setting, seed and exact/minimum gate. [S1]', '',
        'The separate width supplement adds **16 outcomes: eight positive and eight intentional failures**. '
        'It uses `cpu14_inherited_width_top` and the two original 98-record wide-straddle programs. These 16 '
        'are outside the 2,451 total. Canonical native coverage records 143/144 ordinary bins per profile; '
        'the separately preserved width union records 144/144, with zero illegal hits. These are retained '
        'metadata observations, not a new coverage reconstruction. [S5] [S15] [S16]', '',
        '## Tier and delivery-profile inventory', '',
        '`C` means the actual `cpu14_qualified_core` through `cpu13_core`; `B` means '
        '`cpu14_qualified_backend` through `cpu13_backend`; `I` means the manifest classifies an isolated '
        'component. The JSON contains exact counts for every named profile, top-source paths, adapters, '
        'parameters and original acceptance gates. The per-profile column is canonical positive/failure; '
        'for `I`, it is the single isolated run population. [S1] [S3] [S4]', '',
        '| Tier | Path | Actual declared top | Canonical P/F | P/F per profile or isolated | Extra controls |',
        '| --- | --- | --- | ---: | ---: | ---: |']
    labels = {'qualified_core': 'C', 'qualified_backend': 'B', 'unchanged_isolated_component': 'I'}
    for row in record['tiers']:
        c = row['canonical']; p = next(iter(row['profiles'].values()))['canonical']
        out.append(f"| `{row['tier']}` | {labels[row['declared_path']]} | `{row['top']}` | {c['positive']}/{c['intentional_failure']} | {p['positive']}/{p['intentional_failure']} | {row['adapter_controls']['outcomes']} |")
    out += ['', '## Adapter and evidence boundaries', '',
        'The retained module names are compatibility names. `cpu13_core.sv` instantiates '
        '`cpu14_qualified_core`, and `cpu13_backend.sv` instantiates `cpu14_qualified_backend`. SMP/SoC '
        'campaigns instantiate `cpu13_smp`, whose two `cpu13_core` instances use HART_ID 0 and 1. '
        'None of those inherited processor adapters points to the policy core. [S3] [S4] [S17]', '',
        'Full-core profiles use two durable write ports and predictive operand delivery. The standalone '
        'backend compatibility profiles use one durable port and disable predictive early issue to preserve '
        'the original fixture contract. Preserve those differences when constructing current adapters. '
        'The eight operand controls and 24 SMP/SoC value/owner/early-retirement controls establish distinct '
        'passive-checker obligations. [S2]', '',
        f"This review compares every canonical origin contract, checks all 35 top declarations, reconciles the "
        f"2,451 recorded result identities, and compares {record['preserved_evidence_boundary']['source_bindings_checked']} "
        f"retained canonical/width build-source hashes with the current files. The recorded differences are "
        f"{len(record['preserved_evidence_boundary']['source_binding_differences'])}. It does **not** run the legacy "
        'archive validators, reconstruct the native databases, or execute any binary. The original committed '
        'logs, receipts, compiler records and lossless coverage archives remain the evidence boundary. [S2] [S15]', '',
        'The 195 isolated outcomes can retain their original component evidence after explicit source and '
        'applicability review. Their CPU14 classification does not establish that every tested component is '
        'the exact implementation instantiated by CPU15, or that its integration is qualified. The changed '
        '**2,224 canonical core/backend outcomes plus 32 adapter controls** need explicit policy-core/backend '
        'mappings and current execution evidence. Partial current-policy programs remain separately qualified; '
        'this inventory does not assume one-to-one equivalence from similar names. [S1] [S12]', '',
        '## Highest preserved software and platform workloads', '',
        'The highest software level in this corpus is **two-hart M/S/U/Sv39 synchronization software**. '
        'CPU06 explicitly retains SMP Linux as unclaimed, and CPU13 excludes an OS boot from its finite '
        'qualification claim. Linux is not a hidden existing manifest workload or a new prerequisite added '
        'by this inventory. [S6] [S14]', '',
        '| Product | Preserved behavior | Current mapping obligation |',
        '| --- | --- | --- |',
        '| SMP (`smp`) | Emitted M/S/U instructions, real Sv39 mappings, shared AMOADD.D, delegated U ECALLs, '
        'one MSIP interrupt, acknowledged remote SFENCE.VMA/FENCE.I after code/PTE changes. | Map both real '
        'harts, preserve independent ISA/owner models, all 96 canonical outcomes and 12 durable controls. [S7] [S8] |',
        '| Coherent replay (`soc`) | Two loads and dependent results are invalidated by a real peer store; '
        'inclusive replay preserves the older divide and recomputes descendants. Zero traps and interrupts '
        'are exact gates. | Preserve two harts, actual coherence and all 96 canonical outcomes plus 12 '
        'durable controls. [S9] |',
        '| Translated instruction context (`context`) | Real page tables, PMP, fetched CSR/fence code, '
        'remaps/aliases, executable permission changes and instruction-halfword faults; 128 context + '
        '96 fault cells. | Map the core without weakening the original interpreter, exact cell inventory '
        'or negative control. [S10] |',
        '| Ordinary full-core/UVM programs | Generated ISA, dependency/recovery, memory speculation, '
        'virtual alias and width/straddle/fault instruction programs. | Preserve original selections, '
        'feature modes, seeds, checker gates and negative identities in a full explicit map. [S1] [S19] |', '',
        'Both SMP/SoC campaigns hold DMA request inputs inactive. Their MSIP device use does not establish '
        'UART/PLIC qualification. The UVM uncached device address is explicitly byte-backed memory. [S8] [S9] [S19]', '',
        'CPU15 adds prediction ancestry, software policy controls, checkpoint/restore and retained transport '
        'ownership. Its SMP adapter must map those controls and observe the actual accepted/durable request '
        'boundaries, rather than copying the old hierarchical aliases unchanged. Runahead is scoped to '
        'hart zero, centralized mode, M privilege, bare translation, no MPRV and no PMP configuration; the '
        'S/U Sv39 phase cannot be counted as active runahead. [S3] [S8] [S11] [S18]', '',
        'CPU14-specific backend, memory, reset and formal campaigns outside this inherited corpus remain '
        'outside this 35-tier inventory; this report grants them no CPU15 execution credit. [S13]', '',
        '## Deterministic regeneration and read-only validation', '',
        'From the repository root:', '', '```sh',
        'python3 cores/cpu15/verification/current/inherited/run.py generate',
        'python3 cores/cpu15/verification/current/inherited/run.py validate', '```', '',
        '`generate` writes only this directory’s `inventory.json` and `README.md`. `validate` recomputes '
        'both in memory and checks byte equality; it writes no files and launches no subprocess. The JSON '
        'binds every input hash, including this generator, manifests, preserved summary metadata, referenced '
        'source files and reviewed documentation. Its success marker means the inventory is reproducible, '
        'not that inherited CPU15 qualification is complete.', '', '## Source references', '']
    for label, path in REFERENCES.items():
        out.append(f'[{label}]: ../../../../../{path}')
    return '\n'.join(out) + '\n'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('generate', 'validate'))
    args = parser.parse_args()
    record = derive()
    outputs = {OUTPUT: json.dumps(record, indent=2, sort_keys=True) + '\n', REVIEW: render(record)}
    if args.action == 'generate':
        for path, data in outputs.items():
            path.write_text(data)
    else:
        for path, data in outputs.items():
            require(path.read_text() == data, 'Stale or altered inherited inventory: ' + path.name)
    print('CPU15_INHERITED_INVENTORY_PASS canonical=2419 controls=32 tiers=35 policy_execution_credit=0')


if __name__ == '__main__':
    try:
        main()
    except (ValueError, KeyError, OSError) as error:
        print('CPU15_INHERITED_INVENTORY_REJECT ' + str(error))
        raise SystemExit(1)
