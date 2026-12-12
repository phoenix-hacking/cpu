import re, sys
from pathlib import Path

p=Path(sys.argv[1])
for seed in (1,42):
    assert (p/f'seed-{seed}.exit').read_text().strip()=='0'
    s=(p/f'seed-{seed}.log').read_text()
    assert re.search(rf'^CPU15_POLICY_RECOVERY_BEGIN seed={seed} width=4 profiles=6$',s,re.M)
    assert re.findall(r'^CPU15_POLICY_RECOVERY_CASE profile=(\d+)',s,re.M)==list('012345')
    rows=re.findall(r'^CPU15_POLICY_RECOVERY_PASS (.+)$',s,re.M)
    assert len(rows)==1
    c=dict(re.findall(r'(\w+)=(\d+)',rows[0]))
    expected={'cases':6,'architectural_records':330,'physical_writes':24,'coherent_stores':24,'entries':6,'restores':6,'warm_resets':6,'prefetch_admissions':4,'canceled_prefetches':4,'duplicate_responses':6,'coverage_hit':34,'coverage_defined':34}
    assert all(int(c[k])==v for k,v in expected.items()),c
    assert re.findall(r'^CPU15_RA_UVM_PASS (.+)$',s,re.M)==['alu=4 pointer=4 load=4 temporary=4 coherent_writes=24']
    assert re.findall(r'^UVM_(ERROR|FATAL)\s*:\s*(\d+)\s*$',s,re.M)==[('ERROR','0'),('FATAL','0')]
    print(seed,c['checks'],c['architectural_records'],c['physical_writes'])
