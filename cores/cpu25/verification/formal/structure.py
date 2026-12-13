"""Inspect the two FIFO paths and sideband synchronizers after RTL elaboration.

The netlist has ideal flops and memory ports. This is a connectivity check
before technology mapping, with no timing, placement or metastability model.
"""
from pathlib import Path
import json
import subprocess
import sys
import tempfile


def extract(output):
    from pyosys import libyosys as y
    d=y.Design()
    src=' '.join(Path('unit.f').read_text().split())
    for cmd in [f'read_slang --top cpu25_tier_mgr -DSYNTHESIS {src}',
                'proc','opt_dff','opt_clean',f'write_json {output}']:
        y.run_pass(cmd,d)


def require(ok,message):
    if not ok:
        raise ValueError(message)


def check(m):
    nets=m['netnames']
    cells=list(m['cells'].values())
    def bits(name):
        return nets[name]['bits']
    def unique(matches,key):
        require(len(matches)==1,'driver count for '+key)
        return matches[0]
    def reg(name,clk,sync=False):
        if sync:
            require(nets[name]['attributes'].get('ASYNC_REG')=='TRUE','missing attribute '+name)
        q=bits(name)
        flop=unique([c['connections'] for c in cells if c['type']=='$dff'
                     and c['connections']['Q']==q],name)
        require(flop['CLK']==bits(clk),'clock '+name)
        return flop['D']
    def data(name,clk,rst):
        pins=reg(name,clk,True)
        mux=unique([c['connections'] for c in cells if c['type']=='$mux'
                    and c['connections']['Y']==pins],name)
        require(mux['S']==bits(rst) and mux['A']==['0']*len(pins),'reset '+name)
        return mux['B']

    # Release and fault are packed two-bit shift registers, LSB first.
    require(data('release_io','io_clk','rst_n')==['1',bits('release_io')[0]]
            and bits('io_rst_n')==bits('release_io')[1:],'reset release')
    err=data('errors','clk','rst_n')
    src=unique([c['connections'] for c in cells if c['type']=='$logic_or'
                and c['connections']['Y']==err[:1]],'IO fault')
    require(src['A']==bits('mc_error') and src['B']==bits('collision')
            and err[1:]==bits('errors')[:1],'IO fault shift')
    for path,width,wclk,rclk in [('outbound',154,'clk','io_clk'),('inbound',131,'io_clk','clk')]:
        for direction,origin,sink in [('w',wclk,rclk),('r',rclk,wclk)]:
            p=path+'.'+direction
            rst='rst_n' if sink=='clk' else 'io_rst_n'
            reg(p+'gray',origin)
            require(len(bits(p+'gray'))==3 and data(p+'1',sink,rst)==bits(p+'gray'),
                    'non-Gray crossing '+p)
            require(data(p+'2',sink,rst)==bits(p+'1'),'stage bypass '+p)
        mem='\\'+path+'.ram'
        for op,clk in [('rd',['x']),('wr',bits(wclk))]:
            port=unique([c['connections'] for c in cells if c['type']=='$mem'+op+'_v2'
                         and c['parameters']['MEMID']==mem],mem)
            require(len(port['DATA'])==width and port['CLK']==clk and len(port['ADDR'])==2,
                    'memory port '+path)
            if op=='rd':
                require(port['ADDR']==bits(path+'.rbin')[:2],'read pointer '+path)


if __name__=='__main__':
    if len(sys.argv)>1:
        extract(sys.argv[1])
    else:
        with tempfile.TemporaryDirectory() as tmp:
            path=Path(tmp)/'tier.json'
            job=subprocess.run([sys.executable,__file__,str(path)],text=True,
                               stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=240)
            if job.returncode:
                raise RuntimeError(job.stdout[-2000:])
            m=json.loads(path.read_text())['modules']['cpu25_tier_mgr']
        check(m)
        # Negative control. Rewire the second stage to sample the
        # remote pointer directly, leaving the attributes unchanged.
        nets=m['netnames']
        flop=next(c['connections'] for c in m['cells'].values() if c['type']=='$dff'
                  and c['connections']['Q']==nets['outbound.r2']['bits'])
        mux=next(c['connections'] for c in m['cells'].values() if c['type']=='$mux'
                 and c['connections']['Y']==flop['D'])
        mux['B']=nets['outbound.rgray']['bits']
        try:
            check(m)
        except ValueError as error:
            require(str(error)=='stage bypass outbound.r','unrelated negative')
        else:
            raise ValueError('lost first stage was accepted')
        print('CDC_STRUCTURE fifo=2 gray=4 sideband=2 bypass_caught=1')
