from pathlib import Path
from hashlib import sha256
import json
import sys
root=Path(__file__).resolve().parents[4]
out=Path(sys.argv[1]).resolve()
out.mkdir(parents=True,exist_ok=True)
v='cores/cpu15/verification'
tb=root/v/'trigger-completion/cpu15_trigger_completion_tb.sv'
doc=tb.read_text()
assert sha256(tb.read_bytes()).hexdigest()=='6f991bc8be88c7beb823b66b194e515c2fd7030e7774e60b71a66f18bdb806ca', 'Unexpected preserved trigger oracle'
def replace_once(doc,old,new):
    assert doc.count(old)==1, old
    return doc.replace(old,new,1)
doc=replace_once(doc,'module cpu15_trigger_completion_tb','module cpu15_policy_trigger_tb')
doc=replace_once(doc,'cpu15_runahead_core #(','cpu15_policy_core #(')
doc=replace_once(doc,'    .clk_i(clk),.rst_ni(rst_n),.irq_i(12\'b0),.time_i(time_value),','    .policy_debug_o(),.clk_i(clk),.rst_ni(rst_n),.irq_i(12\'b0),.time_i(time_value),')
doc=replace_once(doc,'.external_coherent_idle_i(1\'b1)',".external_coherent_idle_i(provider_outstanding==0)")
# Policy owners encode the independent ISA mode and the reset label; this program does not write a policy CSR.
doc=replace_once(doc,'epoch_owner.domain==0',"epoch_owner.domain=={2'b00,((model.state.privilege==PRIV_M&&model.state.mstatus[17])?model.state.mstatus[12:11]:model.state.privilege),12'b0}")
p=out/'cpu15_policy_trigger_tb.sv'
p.write_text(doc)
d=json.loads((root/v/'policy-recovery/sources.json').read_text())
ls=d['builds']['runahead-reset']['sources'][:-3]
ls+=[v+'/trigger-completion/cpu15_trigger_cov_pkg.sv',str(p.resolve())]
assert all(Path(root/f).exists() for f in ls)
(out/'policy-trigger-sources.f').write_text('\n'.join(ls)+'\n')
