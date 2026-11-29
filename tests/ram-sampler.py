#!/usr/bin/env python3
import csv,subprocess,pathlib
p=subprocess.run(["sh","scripts/ram-sampler.sh","1","0.5"],capture_output=True,text=True,timeout=10)
assert p.returncode==0,(p.stdout,p.stderr)
r=list(csv.reader(p.stdout.splitlines(),delimiter="\t"))
assert len(r)>=2 and len(r[0])==22 and all(len(x)==22 for x in r),r
assert any(x[0]=="system" and int(x[14])>0 for x in r[1:]),r
p=subprocess.run(["sh","scripts/ram-sampler.sh","0","0.5"],capture_output=True)
assert p.returncode==64
print("RAM sampler read-only format and input checks passed")
