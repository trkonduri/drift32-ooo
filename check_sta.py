"""Only accept STA exceptions for constant data on the hardwired zero register."""
from pathlib import Path
import re,sys
log=Path(sys.argv[1]).read_text()
net=Path('mapped.v').read_text()
pins=re.findall(r'^  (\w+)/D\s*$',log,re.M)
assert len(pins)==32, pins
for name in pins:
    cell=net.split(' '+name+' (',1)[1].split(');',1)[0]
    assert ".D(1'h0)" in cell and r'.Q(\rf[0] ' in cell,cell
print('Checked all 32 constant-zero x0 inputs')
