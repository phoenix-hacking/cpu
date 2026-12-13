"""Reproduce the Verilator comparison for the declaration-order portability fix."""
from hashlib import sha256
from pathlib import Path
import os
import subprocess
import tempfile

# W includes the arbitration tag. Other parameters are the link width,
# pipe depth and replay capacity. Cover processor, peripheral and test profiles.
CONFIGS = [(w,256,2,4) for w in (279,280,283,219,31,158,154,131,40)]
CONFIGS += [(w,256,9,2) for w in (280,219,31,158,154,131)]
CONFIGS += [(64,128,3,4),(192,64,5,8),(64,256,1,2)]


def compare():
    rtl=Path("rtl/cpu25_d2d_link.sv")
    current=rtl.read_text()
    decl="  wire any_wire=(|forward_v) || (|reverse_v);\n"
    use="  assign health_o.empty=fill==0 && !out_valid && !any_wire && serializer==0;\n"
    initial=current.replace(decl+use,use+decl)
    if sha256(initial.encode()).hexdigest()!="e288304861addf1efb943e08f2d253b5fdd006945ff803c61112a21547c3e007":
        raise ValueError("Initial link source fingerprint mismatch")
    with tempfile.TemporaryDirectory() as tmp:
        base=Path(tmp)
        source=base/rtl.name
        packages=[n for n in Path('unit.f').read_text().splitlines() if n.endswith('_pkg.sv')]
        for i,(w,width,latency,depth) in enumerate(CONFIGS):
            snapshots=[]
            for n,content in enumerate([initial,current]):
                source.write_text(content)
                target=base/str(i)/str(n)
                target.mkdir(parents=True)
                cmd=[os.environ.get("VERILATOR","verilator"),"--cc","--assert","--timing",
                     "--unroll-count","4",*packages,"rtl/cpu25_sideband_mgr.sv",str(source),
                     "--top-module","cpu25_d2d_link",f"-GW={w}",f"-GWIDTH={width}",
                     f"-GLATENCY={latency}",f"-GDEPTH={depth}","--Mdir",str(target)]
                subprocess.run(cmd,check=True,stdout=subprocess.DEVNULL)
                files={p.name:sha256(p.read_bytes()).hexdigest() for p in target.iterdir()
                       if p.suffix in ('.h','.cpp')}
                if not files:
                    raise ValueError("Missing generated model")
                snapshots.append(files)
            if snapshots[0]!=snapshots[1]:
                raise ValueError("Generated C++ changed for "+str(CONFIGS[i]))
            print(f'LINK_EQ w={w} width={width} latency={latency} depth={depth} identical=1',flush=True)


if __name__=='__main__':
    compare()
