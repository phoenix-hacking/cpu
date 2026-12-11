from pathlib import Path
import sys
base=Path(sys.argv[1]); out=Path(sys.argv[2])
out.mkdir(parents=True,exist_ok=True)
def replace(s,old,new):
    assert s.count(old)==1,old
    return s.replace(old,new,1)
for f in ('core','smp','soc'):
    s=(base/f'cpu15_boot_epoch_{f}.sv').read_text()
    for n in ('core','smp','soc'):s=s.replace(f'cpu15_boot_epoch_{n}',f'cpu15_warm_epoch_{n}')
    if f=='core':
        s=replace(s,'input logic fabric_epoch_idle_i,transport_recycle_ack_i,','input logic warm_i,fabric_epoch_idle_i,transport_recycle_ack_i,')
        s=replace(s,".warm_reset_i(1'b0)",'.warm_reset_i(warm_i)')
    if f=='smp':
        s=replace(s,'input logic[1:0] hart_reset_i,quiesce_i,','input logic[1:0] warm_i,hart_reset_i,quiesce_i,')
        s=replace(s,'.fabric_epoch_idle_i(epoch_idle),','.warm_i(warm_i[h]),.fabric_epoch_idle_i(epoch_idle),')
    if f=='soc':
        s=replace(s,'input logic clk_i,rst_ni,','input logic clk_i,rst_ni,\n  input logic [1:0] warm_i,')
        s=replace(s,".hart_reset_i(2'b00)",".warm_i,.hart_reset_i(2'b00)")
    (out/f'cpu15_warm_epoch_{f}.sv').write_text(s)
