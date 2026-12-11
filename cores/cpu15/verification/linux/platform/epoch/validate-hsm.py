from pathlib import Path
import re,json,sys
path=Path(sys.argv[1])
raw=path.read_text()
def require(ok,message):
    if not ok: raise ValueError(message)
pass_result=re.findall(r'^CHECKED CPU15_SBI_HSM cycles=(\d+) s_events=(\d+)/(\d+) traps=(\d+)/(\d+)\s*$',raw,re.M)
require(len(pass_result)==1 and 'CPU15_SBI_HSM_OK' in raw and '%Fatal' not in raw,
        'No accepted architectural HSM witness')
cycles,s0,s1,t0,t1=map(int,pass_result[0])
require(s0>0 and s1>0,'No real supervisor retirement on both harts')
expr=r'CPU15_BOOT_TRANSPORT tags=(\d+)/(\d+) exhausted=([01])/([01]) accepted=(\d+)/(\d+) completed=(\d+)/(\d+) recycles=(\d+)/(\d+)'
progress=[]
for row in re.findall(expr,raw):
    tag0,tag1,ex0,ex1,a0,a1,c0,c1,r0,r1=map(int,row)
    for tag,a,c,r in [(tag0,a0,c0,r0),(tag1,a1,c1,r1)]:
        require(tag<=65536 and a==tag+65536*r and 0<=a-c<=4,'Invalid transport epoch ledger')
    progress.append(dict(allocated_tags=[tag0,tag1],exhausted=[ex0,ex1],
                 accepted=[a0,a1],completed=[c0,c1],recycles=[r0,r1]))
require(bool(progress) and any(x['recycles'][0]>0 for x in progress),
        'HSM success was not observed after a normal-limit primary guard recycle')
print(json.dumps(dict(cycles=cycles,supervisor_retirements=[s0,s1],traps=[t0,t1],
                      transport_samples=progress),indent=2))
