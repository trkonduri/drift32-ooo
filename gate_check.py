"""Compare post-ICG and RTL issue, external effects and retirement cycles."""
import subprocess, os
from waveform import program

def trace(exe, args):
    r=subprocess.run([exe,*args],capture_output=True,check=True,
                     env=dict(os.environ,TRACE='1'),timeout=180)
    lines=[]
    for raw in r.stderr.splitlines():
        row=raw.split()
        # An instruction without a destination may have don't-care value bits.
        if row[0]==b'R' and row[3]==b'0': row.pop()
        lines.append(row)
    return r.stdout,lines

for args in [('',program()),('c',)]:
    a=trace('obj_dir/Vcore',args)
    b=trace('build45/gate/Vcore',args)
    assert a==b, next(((x,y) for x,y in zip(a[1],b[1]) if x!=y),'length or console mismatch')
    print('Matched post-ICG trace:',args,' '.join(t.decode() for t in a[1][-1]))
