from pathlib import Path
import sys
source,out=map(Path,sys.argv[1:])
s=source.read_text()
for a,b in [
    ('module cpu15_policy_core #','module cpu15_lifetime_policy_core #'),
    ('cpu15_runahead_guard #(.MAX_TAGS(TRANSPORT_MAX_TAGS),.SLOTS(EXP_SLOTS+2)) guard(',
     'cpu15_lifetime_guard #(.MAX_TAGS(TRANSPORT_MAX_TAGS),.SLOTS(EXP_SLOTS+2),.EPOCH_BITS(1)) guard(')
]:
    assert s.count(a)==1,a
    s=s.replace(a,b,1)
out.write_text(s)
