"""Reduce each Yosys gate to a canonical ordered Boolean decision diagram.
An output must reduce to the constant true terminal for every valuation.
Fail closed on unexpected gates, undefined bits, and unproved outputs.
"""
from pathlib import Path
from functools import lru_cache
import json
import tempfile
from pyosys import libyosys as ys
src=Path('rtl/cpu26_ecc_pkg.sv').read_text().split('package cpu26_ecc_pkg;')[1].split('endpackage')[0]
src+=Path('verification/formal/balanced.svh').read_text()
model=Path('verification/formal/ecc.sv').read_text().replace('/* CODE */',src)
with tempfile.TemporaryDirectory() as d:
    path=Path(d)/'proof.sv'
    path.write_text(model)
    design=ys.Design()
    for command in (f'read_verilog -sv {path}', 'hierarchy -top ecc_proof',
                    'proc','opt','techmap','opt','simplemap','check -assert',f'write_json {d}/net.json'):
        ys.run_pass(command,design)
    net=json.loads(Path(d,'net.json').read_text())['modules']['ecc_proof']
nodes=[(1000000000,0,0),(1000000000,1,1)]
unique={}
def node(v,lo,hi):
    if lo==hi: return lo
    key=(v,lo,hi)
    if key not in unique:
        unique[key]=len(nodes)
        nodes.append(key)
    return unique[key]

@lru_cache(None)
def ite(s,t,e):
    if s==0 or e==t: return e
    if s==1: return t
    if (t,e)==(1,0): return s
    v=min(nodes[x][0] for x in (s,t,e))
    def branch(x,k):
        return nodes[x][k] if nodes[x][0]==v else x
    return node(v,ite(branch(s,1),branch(t,1),branch(e,1)),
                  ite(branch(s,2),branch(t,2),branch(e,2)))

values={'0':0,'1':1}
ports=net['ports']
for name in ['data','other','arbitrary_error','a','b']:
    for i in ports[name]['bits']:
        values[i]=node(len(values),0,1)
drivers={}
for c in net['cells'].values():
    pins=c['connections']
    assert len(pins['Y'])==1 and pins['Y'][0] not in drivers
    drivers[pins['Y'][0]]=c['type'],pins

def evaluate(bit):
    if bit in values:return values[bit]
    op,pins=drivers[bit]
    def pin(key):
        v=pins[key][0]
        # Treat every internal don't-care as an independent Boolean input.
        if v=='x':
            i=len(nodes)+300
            return node(i,0,1)
        return evaluate(v)
    a=pin('A')
    if op=='$_NOT_': y=ite(a,0,1)
    elif op=='$_AND_': y=ite(a,pin('B'),0)
    elif op=='$_OR_': y=ite(a,1,pin('B'))
    elif op=='$_XOR_': y=ite(a,ite(pin('B'),0,1),pin('B'))
    elif op=='$_MUX_': y=ite(pin('S'),pin('B'),a)
    else: raise ValueError(op)
    values[bit]=y
    return y
outputs=ports['proved']['bits']
assert len(outputs)==6
for name,bit in zip(('clean','single','double','parity','linear','balanced'),outputs):
    if evaluate(bit)!=1:raise ValueError('nonconstant or false proof: '+name)
    print('ECC_PROVED',name,'nodes',len(nodes),flush=True)
