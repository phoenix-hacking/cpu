"""Create the single-expression revocation control; never edit healthy sources."""
from pathlib import Path
import sys
root,out=map(Path,sys.argv[1:])
source='cores/cpu15/rtl/integrated/cpu15_lsq.sv'
old='''    if(value_prediction_query_valid_i&&replay_valid_o&&replay_token_o==value_prediction_query_token_i)begin
      value_prediction_order_valid_o=1;value_prediction_order_ok_o=0;
    end'''
rtl=(root/source).read_text()
assert rtl.count(old)==1
variant=out/'cpu15_lsq.sv'
variant.write_text(rtl.replace(old,old.replace('value_prediction_order_ok_o=0','value_prediction_order_ok_o=1'),1))
sources=(out.parent/'sources.f').read_text().splitlines()
assert sources.count(source)==1
(out/'sources.f').write_text('\n'.join(str(variant.resolve()) if p==source else p for p in sources)+'\n')
