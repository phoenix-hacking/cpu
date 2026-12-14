#!/usr/bin/env python3
"""Controlled one-cycle controller-reuse ablation, with unchanged memory service."""
from __future__ import annotations
import argparse, importlib.util, json, re
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];OUT=ROOT/'cores/cpu01/verification/backlog4';STAGE=ROOT/'cores/cpu01'
spec=importlib.util.spec_from_file_location('backlog4_e',ROOT/'tools/backlog4-evidence.py');E=importlib.util.module_from_spec(spec);spec.loader.exec_module(E)
FLAGS=['-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-DECLFILENAME']
TOP='cpu01_backlog4_resource_tb'
def bench():
    s=(STAGE/'tb/cpu01_tb.sv').read_text().split('  initial begin : suite\n')[0].replace('module cpu01_tb;','module '+TOP+';')
    s=s.replace('  cpu01_core dut (','`ifdef CPU01_RESOURCE_BASELINE\n  cpu01_resource_baseline dut (\n`else\n  cpu01_core dut (\n`endif')
    return s+(OUT/'resource.sv.inc').read_text()
def baseline():
    s=(STAGE/'rtl/cpu01_core.sv').read_text().replace('module cpu01_core #(','module cpu01_resource_baseline #(')
    s=s.replace('FETCH_REQ, FETCH_RSP, EXECUTE, DATA_REQ, DATA_RSP, HALTED','FETCH_REQ, FETCH_RSP, EXECUTE, DATA_REQ, DATA_RSP, HALTED, COMPLETE_WAIT')
    s=s.replace('    state_q <= FETCH_REQ;\n  endtask','    state_q <= COMPLETE_WAIT;\n  endtask')
    s=s.replace('        HALTED: ;','        COMPLETE_WAIT: state_q <= FETCH_REQ;\n        HALTED: ;')
    return s
def files():return [E.rel(STAGE/p) for p in (STAGE/'rtl.f').read_text().splitlines()]+[E.rel(STAGE/'tb/cpu01_ref_pkg.sv'),E.rel(OUT/'cpu01_resource_baseline.sv'),E.rel(OUT/(TOP+'.sv'))]
def sources():
    names=files()+['tools/cpu01-backlog4-resource.py','tools/backlog4-evidence.py','cores/cpu01/tb/cpu01_tb.sv','cores/cpu01/rtl.f',E.rel(OUT/'resource.sv.inc'),E.rel(OUT/'resource.md')]
    return {n:E.sha(ROOT/n) for n in sorted(set(names))}
def parse(text,code):
    E.positive(text,code);traces={};cells={}
    for m,n,i,t in re.findall(r'^CPU01_RESOURCE_TRACE mix=(\d+) size=(\d+) event=(\d+) trace=([0-9a-f]+)$',text,re.M):
        k=(int(m),int(n));a=traces.setdefault(k,[])
        if int(i)!=len(a)+1:raise ValueError('Duplicate or missing architectural trace')
        a.append(t)
    for match in re.finditer(r'^CPU01_RESOURCE_CELL mix=(\d+) size=(\d+) retired=(\d+) events=(\d+) cycles=(\d+) requests=(\d+) data=(\d+) writes=(\d+) peak_instructions=(\d+) peak_bus=(\d+) serial_cycles=(\d+)$',text,re.M):
        m,n,ret,events,cyc,req,data,writes,peak,bus,busy=map(int,match.groups());key=(m,n)
        if key in cells or events!=ret+1 or len(traces.get(key,[]))!=events or peak!=1 or bus!=1 or busy<=0 or req!=events+data:raise ValueError('Invalid resource witness')
        if ret!=4+n*{0:1,1:3,2:2}[m] or data!=(2*n if m==1 else 0) or writes!=(n if m==1 else 0):raise ValueError('Changed architectural work')
        cells[key]={'retired':ret,'events':events,'cycles':cyc,'requests':req,'data':data,'writes':writes,'peak_instructions':peak,'peak_bus':bus,'serial_cycles':busy,'trace_sha256':E.fingerprint(traces[key])}
    if set(cells)!={(m,n) for m in range(3) for n in (64,256)} or re.findall(r'^CPU01_RESOURCE_PASS cases=(\d+) compared=(\d+)$',text,re.M)!=[('6',str(sum(x['events'] for x in cells.values())))]:raise ValueError('Incomplete resource campaign')
    return {f'mix={k[0]} size={k[1]}':v for k,v in sorted(cells.items())}
def reduce(r):
    if len(r['builds'])!=2 or len(r['runs'])!=4:raise ValueError('Wrong controlled experiment inventory')
    for i,b in enumerate(r['builds']):E.validate_build(b,1,'resource-'+str(i),files(),TOP,FLAGS+(['+define+CPU01_RESOURCE_BASELINE'] if i else []))
    measured=[]
    for record,build,name,args,negative in zip(r['runs'],[0,1,0,0],['resource-production','resource-baseline','resource-negative','resource-repair'],[[],[],['+CORRUPT_WITNESS'],[]],[False,False,True,False]):
        text=E.validate_run(record,r['builds'][build],1,name,args)
        if negative:E.negative(text,record['exit_code'],'CPU01_RESOURCE_OWNER')
        else:measured.append(parse(text,record['exit_code']))
    actual,baseline_data,repair=measured
    if actual!=repair:raise ValueError('Repaired production campaign changed')
    for k,a in actual.items():
        b=baseline_data[k]
        if any(a[x]!=b[x] for x in ('retired','events','requests','data','writes','trace_sha256')):raise ValueError('Controlled baseline did different work')
        if b['cycles']-a['cycles']!=a['retired'] or a['cycles']!=4*a['events']+3*a['data']:raise ValueError('Resource cycle accounting differs')
    return {'production':actual,'baseline':baseline_data}
def check():
    r=json.loads((OUT/'resource-results.json').read_text())
    if r['source_hashes']!=sources() or (OUT/(TOP+'.sv')).read_text()!=bench() or (OUT/'cpu01_resource_baseline.sv').read_text()!=baseline():raise ValueError('Stale resource sources')
    metrics=reduce(r)
    if r['metrics']!=metrics or r['cells']!={k:1 for k in metrics['production']} or r['status']!='pass' or r['defined']!=6 or r['unhit']:raise ValueError('Changed resource report')
    print('PASS CPU01 controlled controller-reuse experiment: 6 paired workloads, exact traces and single-owner ceiling; repaired replay and exact checker negative')
    return r
def run(tool):
    OUT.mkdir(parents=True,exist_ok=True);(OUT/(TOP+'.sv')).write_text(bench());(OUT/'cpu01_resource_baseline.sv').write_text(baseline())
    builds=[E.build(1,'resource-'+str(i),tool,files(),TOP,FLAGS+(['+define+CPU01_RESOURCE_BASELINE'] if i else [])) for i in range(2)]
    runs=[E.run(1,n,builds[i],args) for n,i,args in [('resource-production',0,[]),('resource-baseline',1,[]),('resource-negative',0,['+CORRUPT_WITNESS']),('resource-repair',0,[])]]
    r={'schema_version':1,'status':'pass','source_hashes':sources(),'builds':builds,'runs':runs,'defined':6,'unhit':[]};r['metrics']=reduce(r);r['cells']={k:1 for k in r['metrics']['production']}
    (OUT/'resource-results.json').write_text(json.dumps(r,sort_keys=True,indent=2)+'\n');check()
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('action',choices=['run','check']);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));a=p.parse_args();run(a.verilator) if a.action=='run' else check()
