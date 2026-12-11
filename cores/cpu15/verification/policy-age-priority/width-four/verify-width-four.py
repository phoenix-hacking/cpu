#!/usr/bin/env python3
"""Accept only the exact width-four two-seed, three-epoch actual replay/branch fixture."""
import re
import sys
from pathlib import Path

def require(test, label):
    if not test:
        raise ValueError(label)

def read(path, name, labels):
    pattern = re.compile("^" + name + "".join(f" {field}=([0-9]+)" for field in labels) + "$", flags=re.MULTILINE)
    return [tuple(map(int, m.groups())) for m in pattern.finditer(path)]

def verify(root):
    total = 0
    for seed in (1, 42):
        prefix = root / f"seed-{seed}"
        require(prefix.with_suffix(".exit").read_text().strip()=="0", f"failed process for seed {seed}")
        log = prefix.with_suffix(".log").read_text()
        require(not re.search(r"%Fatal|%Error|Assertion failed|Aborting", log), f"simulator failure for seed {seed}")
        require(read(log, "CPU15_AGE_BEGIN", ("seed","width","profiles","epochs"))==[(seed,4,1,3)],
                f"wrong seed or model configuration {seed}")
        a=read(log,"CPU15_AGE_OVERLAP",("epoch","cycle","replay","branch"))
        b=read(log,"CPU15_AGE_VALIDATION",("epoch","cycle","token"))
        require(len(a)==len(b)==3, f"missing or duplicate events for seed {seed}")
        for k,(overlap,validation) in enumerate(zip(a,b,strict=True)):
            epoch, cycle, older, younger=overlap
            require(epoch==k and older>0 and younger>older and validation==(epoch,cycle-1,older),
                    f"incorrect age/edge product for seed {seed}, epoch {k}")
        rows=read(log,"CPU15_AGE_CASE",("profile","records","predictions","uses","validations","replays","branches",
                                             "duplicates","owners","warm_resets","epochs"))
        require(len(rows)==1, f"missing end-to-end oracle pass for seed {seed}")
        profile,records,predictions,uses,validations,replays,branches,duplicates,owners,resets,epochs=rows[0]
        require(profile==1 and records>0 and uses>=3 and owners>0 and
                (predictions,validations,replays,branches,duplicates,resets,epochs)==(3,3,3,3,3,2,3),
                f"incomplete oracle inventory for seed {seed}")
        require(log.count("CPU15_AGE_PASS cases=1 ")==1, f"incomplete campaign pass for seed {seed}")
        total+=records
    return total

if __name__=="__main__":
    print(f"VERIFIED 6 genuine replay/branch overlap cases, {verify(Path(sys.argv[1]))} architectural records")
