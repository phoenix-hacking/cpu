from pathlib import Path
import sys
guard,bench,out=map(Path,sys.argv[1:])
out.mkdir(parents=True,exist_ok=True)
def one(s,a,b):
    assert s.count(a)==1,a
    return s.replace(a,b,1)
s=guard.read_text()
s=one(s,'module cpu15_lifetime_guard #','module cpu15_lifetime_near_max_guard #')
s=one(s,'warm_resets_o<=0;recycles_o<=0;',"warm_resets_o<=64'hfffffffffffffffe;recycles_o<=0;")
(out/'cpu15_lifetime_near_max_guard.sv').write_text(s)
s=bench.read_text().replace('cpu15_lifetime_tb','cpu15_lifetime_near_max_tb').replace('cpu15_lifetime_guard #','cpu15_lifetime_near_max_guard #')
s=one(s,'parameter int EPOCH_BITS=2','parameter int EPOCH_BITS=64')
s=one(s,"localparam logic[63:0] LAST=64'(2**EPOCH_BITS-1);","localparam logic[63:0] LAST=64'hffffffffffffffff;")
s=one(s,'require(epoch==0&&!stop&&local_reset_n&&!out_live,',"require(epoch==LAST-64'd1&&!stop&&local_reset_n&&!out_live,")
s=one(s,'for(logic[63:0] e=1;e<=LAST;e++)normal_reset(e);','normal_reset(LAST);')
s=one(s,'    normal_reset(1);','    normal_reset(LAST);')
(out/'cpu15_lifetime_near_max_tb.sv').write_text(s)
