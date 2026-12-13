"""Estimate logical cost on a single 64-bit lane with no memory macro."""
import json
from collections import Counter
from pathlib import Path
import tempfile
from pyosys import libyosys as ys

functions=Path('rtl/cpu26_ecc_pkg.sv').read_text().split('package cpu26_ecc_pkg;')[1].split('endpackage')[0]
balanced=Path('verification/formal/balanced.svh').read_text().replace('parallel_checks','checks')
alternative=functions[:functions.index('  function automatic logic [6:0] checks')]+balanced+functions.split('endfunction',1)[1]
variants={
    'parity':('input [64:0] code,output [64:0] encoded,output bad',
              'assign encoded={^data,data};assign bad=^code;'),
    'secded':('input [71:0] code,output [71:0] encoded,output [72:0] result',
              functions+'\nassign encoded=encode(data);assign result=decode(code);')
}
variants['balanced']=(variants['secded'][0],variants['secded'][1].replace(functions,alternative))
for key,(ports,body) in variants.items():
    with tempfile.TemporaryDirectory() as d:
        sv=Path(d)/'cost.sv'
        sv.write_text(f'module cost(input [63:0] data,{ports});\n{body}\nendmodule\n')
        design=ys.Design()
        for cmd in (f'read_verilog -sv {sv}','synth -top cost -noabc','check -assert',f'write_json {d}/cost.json'):
            ys.run_pass(cmd,design)
        net=json.loads(Path(d,'cost.json').read_text())['modules']['cost']
        depth={'0':0,'1':0,'x':0}
        for p in net['ports'].values():
            if p['direction']=='input':depth.update({b:0 for b in p['bits']})
        cells=list(net['cells'].values())
        types=Counter(c['type'] for c in cells)
        while cells:
            remaining=[]
            for cell in cells:
                ports=cell['connections']
                inputs=[b for name,bits in ports.items() if name!='Y' for b in bits]
                if all(b in depth for b in inputs):
                    depth[ports['Y'][0]]=max(depth[b] for b in inputs)+1
                else:remaining.append(cell)
            assert len(remaining)<len(cells)
            cells=remaining
        print('LANE_COST',key,'gates',sum(types.values()),'levels',max(depth.values()),dict(types),flush=True)
