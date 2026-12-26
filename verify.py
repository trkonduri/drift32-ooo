"""Independent sequential RV32IM checker. Consume Verilator retire events in order."""
import os
from pathlib import Path
import subprocess
import tempfile

MASK = (1 << 32) - 1
BREAK = 0x00100073
WIN = 'CJQXabdefghiklmnoprstuvwy'


def sx(n, bits=32):
    sign = 1 << (bits - 1)
    return (n ^ sign) - sign


def compare(image, keys='', *, expect_fault=False, log=None):
    # Save trace outside RAM to keep the large Dhrystone check bounded.
    ram = bytearray(65536)
    code = Path(image).read_bytes()
    ram[:len(code)] = code
    regs = [0]*32
    pc = 0
    rx = iter(keys.encode())
    tx = bytearray()
    pending_store = None
    count = 0
    with tempfile.TemporaryFile('w+t') as trace:
        result = subprocess.run([os.environ.get("SIM","./obj_dir/Vcore"), keys, image], env=dict(os.environ, TRACE='1'),
                                stdout=subprocess.PIPE, stderr=trace, timeout=90)
        trace.seek(0)
        for line in trace:
            if log is not None:
                log.append(line.strip())
            if line.startswith('S '):
                assert pending_store is None
                pending_store = list(map(int, line.split()[1:]))
            if not line.startswith('R '):
                continue
            _, step, ip, dest, value = line.split()
            assert pc == int(ip), (line, pc)
            count += 1
            w = int.from_bytes(ram[pc:pc+4], 'little')
            op, f, rd = w & 127, (w >> 12) & 7, (w >> 7) & 31
            a, b = regs[(w >> 15) & 31], regs[(w >> 20) & 31]
            imm = sx(w >> 20, 12)
            upper = w & 0xfffff000
            nxt = pc + 4
            v = None
            if op == 55:
                v = upper
            elif op == 23:
                v = upper + pc
            elif op == 111:
                v = nxt
                off = ((w>>31)<<20) | (w&0xff000) | ((w>>20&1)<<11) | ((w>>21&1023)<<1)
                nxt = pc + sx(off, 21)
            elif op == 103:
                v, nxt = nxt, (a + imm) & ~1
            elif op == 99:
                off = ((w>>31)<<12) | ((w>>7&1)<<11) | ((w>>25&63)<<5) | ((w>>8&15)<<1)
                if [a==b, a!=b, False, False, sx(a)<sx(b), sx(a)>=sx(b), a<b, a>=b][f]:
                    nxt = pc + sx(off, 13)
            elif op == 51 and w>>25 == 1:
                left,right=sx(a),sx(b)
                q=abs(left)//abs(right) if b else 0
                if (left<0)!=(right<0):
                    q=-q
                v=[a*b,left*right>>32,left*b>>32,a*b>>32,
                   q if b else MASK,a//b if b else MASK,
                   left-q*right,a%b if b else a][f]
            elif op in (19, 51):
                if op == 19:
                    b = imm & MASK
                shift = b & 31
                right = sx(a) if w & (1<<30) else a
                plus = a-b if op == 51 and w>>25 == 32 else a+b
                v = [plus, a<<shift, sx(a)<sx(b), a<b, a^b, right>>shift, a|b, a&b][f]
            elif op == 3:
                address = (a+imm) & MASK
                size = 1 << (f & 3)
                if address == 65540:
                    v = next(rx)
                else:
                    assert address+size <= 65536 and address % size == 0
                    v = int.from_bytes(ram[address:address+size], 'little', signed=f<4)
            elif op == 35:
                size = 1 << f
                address = (a+sx((w>>25)<<5 | rd,12)) & MASK
                offset = address & 3
                assert pending_store == [int(step), address, (b<<(8*offset))&MASK, ((1<<size)-1)<<offset]
                pending_store = None
                if address == 65536:
                    tx.append(b & 255)
                else:
                    assert address+size <= 65536 and address % size == 0
                    ram[address:address+size] = b.to_bytes(4,'little')[:size]
            else:
                assert op == 15, hex(w)
            if v is None:
                rd = 0
            assert int(dest) == rd
            if rd:
                regs[rd] = v & MASK
                assert regs[rd] == int(value), (count, hex(w), line, regs[rd])
            pc = nxt & MASK
        assert not pending_store and tx == result.stdout
        end = int.from_bytes(ram[pc:pc+4], 'little')
        if expect_fault:
            assert result.returncode == 1 and line.startswith(f'Trap at PC {pc:x} ins {end:x}')
        else:
            assert result.returncode == 0 and end == BREAK, (result.returncode, line, pc)
        return count


if __name__ == '__main__':
    import sys
    print('Matched retirements:', compare(sys.argv[1], sys.argv[2] if len(sys.argv)>2 else ''))
