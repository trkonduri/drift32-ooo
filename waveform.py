"""Generate the same conflict, refill and partial-write trace on every run."""
from pathlib import Path
import struct, subprocess, os

def load(rd,offset):
    return offset<<20 | 2<<12 | rd<<7 | 3

def program():
    # 128 and 640 share the 512-byte L1 index and have distinct 1 KiB L2 indices.
    words=[load(1,128), 0x00708113, 0x02a00193, load(4,128),
           load(5,640),load(6,128), 0x083000a3, load(7,128),0x00100073]
    image=bytearray(644)
    for j,w in enumerate(words): struct.pack_into('<I',image,j*4,w)
    struct.pack_into('<I',image,128,5)
    struct.pack_into('<I',image,640,9)
    rom=Path('build45/conflict.bin')
    rom.write_bytes(image)
    return rom

if __name__=='__main__':
    run=subprocess.run(['build45/wave/Vcore','',program()],check=True,
                       env=dict(os.environ,TRACE='1'),text=True,capture_output=True)
    print(run.stderr)
    assert 'L1 1, L2 1, misses 3' in run.stderr
    assert [int(l.split()[4]) for l in run.stderr.splitlines() if l.startswith('R ') and int(l.split()[3])]==[5,12,42,5,9,5,0x2a05]
    rows=[list(map(int,l.split())) for l in Path('build45/samples.txt').read_text().splitlines()]
    assert len(rows)==18 and [r[0] for r in rows if r[6]]==[4,9,16]
    assert [r[0] for r in rows if r[4]]==[11]
    x0,dx=180,32
    svg=['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1400 570" width="1400" height="570" font-family="DejaVu Sans,sans-serif">',
         '<rect width="1400" height="570" rx="16" fill="#10233b"/>']
    def label(x,y,s,size=16,color='#edf6ff',anchor='start'):
        svg.append(f'<text x="{x}" y="{y}" fill="{color}" font-size="{size}" text-anchor="{anchor}">{s}</text>')
    label(30,44,'Drift32-OOO    /    Data-cache conflict and recovery',26)
    label(30,79,'Cycle')
    for j,r in enumerate(rows):
        x=x0+j*dx
        label(x+16,79,r[0],14,'#c1d4ea','middle')
        svg.append(f'<path d="M{x} 90v385" stroke="#2e4560"/>')
    for k,(name,fn) in enumerate([('LSU issue',lambda r:r[1]&4),('L1 hit',lambda r:r[3]),('L2 hit',lambda r:r[4]),
        ('Cache miss',lambda r:r[5]),('RAM read',lambda r:r[6]),('Store',lambda r:r[8]),('Retire count',lambda r:r[9]),('ROB entries',lambda r:r[10])]):
        y=125+48*k
        label(30,y-5,name)
        if k<6:
            path=f'M{x0} {y}'+''.join(f' V{y-25*bool(fn(r))}h{dx}' for r in rows)
            color=['#88baff','#6de5c5','#6de5c5','#ffba75','#88baff','#ffba75'][k]
            svg.append(f'<path d="{path}" stroke="{color}" fill="none" stroke-width="3"/>')
        else:
            for j,r in enumerate(rows):
                v=fn(r)
                label(x0+16+j*dx,y-5,v,16,'#78eed1' if v else '#7f96ad','middle')
    label(30,513,'C4   RAM returns 5',18,'#88baff')
    label(365,513,'C6   L1 hit',18,'#6de5c5')
    label(650,513,'C11   L2 hit',18,'#6de5c5')
    label(950,513,'C13   Byte store invalidates both copies',18,'#ffba75')
    label(30,548,'C16   RAM returns 0x00002A05 after the partial store. The last load retires in C18.',18)
    Path('waveform.svg').write_text('\n'.join(svg+['</svg>'])+'\n')
