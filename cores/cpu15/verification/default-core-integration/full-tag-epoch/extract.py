from pathlib import Path
from hashlib import sha256
import sys
root,out=map(Path,sys.argv[1:])
p=root/'cores/cpu15/rtl/policy_integrated/cpu15_policy_core.sv'
text=p.read_text()
start=text.index('module cpu15_policy_warm_epoch_guard #(')
end=text.index('\nendmodule',start)+len('\nendmodule')
(out/'cpu15_policy_warm_epoch_guard.sv').write_text('`timescale 1ns/1ps\n'+text[start:end]+'\n')
print(sha256(text[start:end].encode()).hexdigest())
