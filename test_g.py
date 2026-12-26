"""RV32G instruction-level regressions. Run with make test-g on Linux."""
import ctypes, math, os, random, struct, subprocess
from pathlib import Path

out=Path('build45/rv32g')
rng=random.Random(32)
mask=0xffffffff
def run(path, fault=False):
    p=subprocess.run([out/'Vcore','',path],capture_output=True,text=True,
                     env=dict(os.environ,TRACE='1'),timeout=30)
    assert p.returncode==int(fault),p.stderr[-800:]
    return [list(map(int,l.split()[1:])) for l in p.stderr.splitlines() if l.startswith('R ')], [
            list(map(int,l.split()[1:])) for l in p.stderr.splitlines() if l.startswith('S ')]
r,w=run(out/'demo.bin')
assert len(r)==23 and r[-3][3]==49 and r[-2][3]==0
assert [v for _,a,v,_ in w if a==4096]==[42,48,49]
print('PASS compiled RV32G program')
def test(words,payload=b'',fault=False):
    image=struct.pack('<'+'I'*(len(words)+2),0x80b7,*words,0x100073)
    assert len(image)<32768 and len(payload)<=32768
    p=out/'vectors.bin'
    p.write_bytes(image.ljust(32768,b'\0')+payload)
    return run(p,fault)
def ld(d,off,dbl=False,integer=False):
    return off<<20|1<<15|(2+dbl)<<12|d<<7|(3 if integer else 7)
def st(s,off,dbl=False,integer=False):
    return (off>>5)<<25|s<<20|1<<15|(2+dbl)<<12|(off&31)<<7|(35 if integer else 39)
def alu(fn,f=0,dbl=False,t=3):
    return fn<<27|dbl<<25|t<<20|2<<15|f<<12|5<<7|0x53
def csr(f,s=0,c=1):
    return c<<20|s<<15|f<<12|6<<7|0x73
def signed(n):
    return n if n<2**31 else n-2**32

words=[]; data=bytearray(); expected=[]
for a,b in [(2**31,mask),(0,0),(mask,0),(1,2)]+[(rng.getrandbits(32),rng.getrandbits(32)) for _ in range(80)]:
    words.extend([ld(2,len(data),integer=True),ld(3,len(data)+4,integer=True)])
    data+=struct.pack('<II',a,b)
    u,v=signed(a),signed(b)
    q=abs(u)//abs(v)*(-1 if u*v<0 else 1) if v else -1
    expected.extend([n&mask for n in (a*b,u*v>>32,u*b>>32,a*b>>32,q,a//b if b else mask,u-q*v,a%b if b else a)])
    words.extend(1<<25|3<<20|2<<15|f<<12|5<<7|51 for f in range(8))
r,_=test(words,data)
assert [v for _,_,d,v in r if d==5]==expected
print('PASS 672 multiply/divide results')
def atomic(fn,t=2):
    return fn<<27|3<<25|t<<20|1<<15|2<<12|5<<7|47
a,b=mask-2,7
words=[ld(2,4,integer=True)]
expected=[]
for fn in (1,0,4,12,8,16,20,24,28):
    words+=[atomic(fn),ld(7,0,integer=True)]
    expected.append(a)
    a={1:b,0:a+b,4:a^b,12:a&b,8:a|b,16:min(signed(a),b),20:max(signed(a),b),24:min(a,b),28:max(a,b)}[fn]&mask
    expected.append(a)
words+=[atomic(2,0),atomic(3),atomic(3),atomic(2,0),st(2,0,integer=True),atomic(3)]
r,_=test(words,struct.pack('<II',mask-2,b))
assert [v for _,_,d,v in r if d in (5,7)]==expected+[a,0,1,b,1]
print('PASS word AMOs, LR/SC success, failure and intervening store')
# Write a new ADDI over the next instruction then refetch through FENCE.I.
r,_=test([ld(2,0,integer=True),0x00202a23,0x100f,0x13,0x13],struct.pack('<I',0x02a00293))
assert r[-1][2:]==[5,42]
for bad in (atomic(2,2),csr(1,c=0xfff),alu(0,5),alu(11,t=3),alu(30,dbl=True,t=0),0x0010b107):
    r,w=test([bad],fault=True)
    assert len(r)==1 and not w
print('PASS FENCE.I self-modification and precise illegal/misaligned traps')

lib=ctypes.CDLL('libm.so.6')
for dbl in (False,True):
    bits=64 if dbl else 32
    fmt='<d' if dbl else '<f'
    typ=ctypes.c_double if dbl else ctypes.c_float
    fma=lib.fma if dbl else lib.fmaf
    fma.restype=typ; fma.argtypes=[typ]*3
    def raw(x):
        if math.isnan(x):return 0x7ff8000000000000 if dbl else 0x7fc00000
        return int.from_bytes(struct.pack(fmt,typ(x).value),'little')
    def real(n):
        return struct.unpack(fmt,n.to_bytes(bits//8,'little'))[0]
    def finite():
        while True:
            x=real(rng.getrandbits(bits))
            if math.isfinite(x) and x:return x
    words=[]; payload=bytearray(); expected=[]
    cases=[(1.,2.,-2.),(-0.,-1.,-0.),(real(1),2.,real(3)),(1.5,3.25,-6.5)]
    cases.extend((finite(),finite(),finite()) for _ in range(72))
    for a,b,c in cases:
        for d,x in enumerate([a,b,c],2):
            words.append(ld(d,len(payload),dbl))
            payload+=struct.pack(fmt,x)
        ops=[(alu(j,dbl=dbl),n) for j,n in enumerate([a+b,a-b,a*b,a/b])]
        if a>=0:ops.append((alu(11,dbl=dbl,t=0),math.sqrt(a)))
        for k in range(4):
            ops.append((4<<27|dbl<<25|3<<20|2<<15|5<<7|(0x43+4*k), fma(-a if k&2 else a,b,-c if k&1 else c)))
        for op,n in ops:
            words.extend([op,st(5,2000,dbl)])
            expected.append((op,a,b,c,raw(n)))
    _,w=test(words,payload)
    values=[v for _,_,v,_ in w]
    if dbl:values=[lo|hi<<32 for lo,hi in zip(values[::2],values[1::2])]
    assert len(values)==len(expected)
    for val,(op,a,b,c,ref) in zip(values,expected):
        assert val==ref,(hex(op),a,b,c,hex(val),hex(ref))
    print('PASS',len(values),'binary'+str(bits),'arithmetic and fused results')

# Direct flag, saturation, signed zero, NaN, classification and conversion tests.
def check(op,a,b=0,*,dbl=False,integer=False,src_int=False,src_d=None,rm=0):
    if src_d is None:src_d=dbl
    code=[csr(5,rm,2),ld(2,0,src_d and not src_int,src_int),ld(3,8,dbl),op,csr(2)]
    if not integer:code.append(st(5,24,dbl))
    r,w=test(code,struct.pack('<QQ',a,b))
    value=r[4][3] if integer else sum(v<<(32*k) for k,(_,_,v,_) in enumerate(w))
    return value,r[5][3]
one=0x3f800000
assert check(alu(3),one,0)==(0x7f800000,8)
assert check(alu(3),0,0)==(0x7fc00000,16)
assert check(alu(2),0x7f7fffff,0x40000000)==(0x7f800000,5)
assert check(alu(3),1,0x40000000)==(0,3)
assert check(alu(11,t=0),0xbf800000)==(0x7fc00000,16)
for mode,expected in enumerate([one,one,one,one+1,one+1]):
    assert check(alu(0,7),one,0x33800000,rm=mode)==(expected,1)
    assert check(alu(0,mode),one,0x33800000)==(expected,1)
for dbl in (False,True):
    sign=1<<(63 if dbl else 31)
    inf=0x7ff0000000000000 if dbl else 0x7f800000
    normal=0x3ff0000000000000 if dbl else one
    quiet=inf|(1<<(51 if dbl else 22))
    for k,value in enumerate([sign|inf,sign|normal,sign|1,sign,0,1,normal,inf,inf|1,quiet]):
        assert check(alu(28,1,dbl,0),value,dbl=dbl,integer=True)==(1<<k,0)
    for f,expected in enumerate([sign|normal,normal,sign|normal]):
        assert check(alu(4,f,dbl),normal,sign,dbl=dbl)==(expected,0)
    assert check(alu(5,0,dbl),0,sign,dbl=dbl)==(sign,0)
    assert check(alu(5,1,dbl),0,sign,dbl=dbl)==(0,0)
    assert check(alu(5,1,dbl),normal,inf|1,dbl=dbl)==(normal,16)
    assert check(alu(20,2,dbl),quiet,0,dbl=dbl,integer=True)==(0,0)
    assert check(alu(20,1,dbl),quiet,0,dbl=dbl,integer=True)==(0,16)
    assert check(alu(20,0,dbl),sign,0,dbl=dbl,integer=True)==(1,0)
    assert check(alu(24,0,dbl,0),quiet,dbl=dbl,integer=True)==(0x7fffffff,16)
    assert check(alu(24,0,dbl,1),sign|normal,dbl=dbl,integer=True)==(0,16)
    assert check(alu(26,0,dbl,0),mask,dbl=dbl,src_int=True)==(sign|normal,0)
    assert check(alu(26,0,dbl,1),mask,dbl=dbl,src_int=True)==((0x41efffffffe00000,0) if dbl else (0x4f800000,1))
assert check(alu(8,0,False,1),0x3ff0000000000000,src_d=True)==(one,0)
assert check(alu(8,0,True,0),one,dbl=True,src_d=False)==(0x3ff0000000000000,0)
assert check(alu(0),one,one,src_d=True)==(0x7fc00000,0) # malformed NaN box
assert check(alu(30,t=0),0x7fa12345,src_int=True)==(0x7fa12345,0)
assert check(alu(28,t=0),0x7fa12345,integer=True)==(0x7fa12345,0)
r,_=test([csr(5,3),csr(6,4),csr(7,1),ld(2,0,integer=True),
          csr(1,2),csr(2,2),csr(3,2),csr(2)],struct.pack('<I',9))
assert [v for _,_,d,v in r if d==6]==[0,3,7,6,9,9,0]
print('PASS F/D flags, rounding, boxing, conversion, comparisons and all CSR forms')
