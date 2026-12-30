"""Check the actual MMIO stream against independently calculated clues."""
import random, struct, sys, tempfile
from pathlib import Path
from verify import BREAK, WIN, compare
import subprocess
import string

cells = string.ascii_lowercase[:25]
mines = set("cjqx")
def clue(key):
    y, x = divmod(cells.index(key), 5)
    return str(sum(max(abs(i//5-y), abs(i%5-x)) <= 1
                   for i, k in enumerate(cells) if k in mines))

def run(keys, outcome):
    output = subprocess.check_output(["./obj_dir/Vcore", keys], text=True)
    lines = output.splitlines()
    assert lines[-1] == outcome, output
    return "".join(lines[-6:-1]).replace(" ", "")

won = run("CJQX" + "".join(k for k in cells if k not in mines), "MINESWEEPER CLEAR")
assert won == "".join("!" if k in mines else clue(k) for k in cells)
assert run("ac", "SIGNAL LOST") == "01*de01hij11mnopqrstuvwxy"
for k in sorted(mines):
    assert run(k.upper()+k+k.upper()+k, "SIGNAL LOST") == cells.replace(k, "*")
print("PASS: win, flood reveal, marker protection and all four hazards")



def execute(words, fault=False):
    log = []
    with tempfile.TemporaryDirectory() as directory:
        rom = Path(directory)/'test.bin'
        rom.write_bytes(b''.join(struct.pack('<I', w) for w in [*words, BREAK]))
        compare(rom, expect_fault=fault, log=log)
    return log


def addi(d, a, n):
    return ((n & 4095)<<20) | (a<<15) | (d<<7) | 19


def load(d, a, n, f=2):
    return ((n & 4095)<<20) | (a<<15) | (f<<12) | (d<<7) | 3


def store(b, a, n, f=2):
    return (n>>5)<<25 | b<<20 | a<<15 | f<<12 | (n&31)<<7 | 35


# Load x1, capture its old version in x2, then overwrite x1. The younger
# writer can issue during a miss. The consumer must see the returning load.
example = [load(1,0,128), addi(2,1,7), addi(1,0,35), addi(3,1,0),
           0x00310233, store(4,0,132)]
trace = execute(example)
issued = {int(p):int(c) for typ,c,unit,p in (l.split() for l in trace if l.startswith('I '))}
commits = [int(l.split()[2]) for l in trace if l.startswith('R ')]
# The one-cycle RAM response is now visible to wakeup/select in the same
# cycle as the LSU response, so the dependent ADDI may issue alongside `L`.
assert issued[8] < issued[4] and issued[4] == int(next(l for l in trace if l.startswith("L ")).split()[1]) and commits == list(range(0,24,4))
assert any(l.endswith(' 132 42 15') and l.startswith('S ') for l in trace)
print('PASS: refill forwarding with two versions of x1')
# A draining store blocks the load port but not independent integer work.
blocked = execute([store(0,0,128), load(1,0,128), addi(2,0,42)])
times = {int(p):int(c) for typ,c,unit,p in (l.split() for l in blocked if l.startswith('I '))}
assert times[8] < times[4]
assert [int(l.split()[2]) for l in blocked if l.startswith('R ')] == [0,4,8]
print('PASS: younger PC 8 issued at cycle',times[8], 'before PC 4 at', times[4])
# Retire a store in slot one and replace its buffer while it drains.
burst = execute([addi(2,0,42), store(0,0,128), store(2,0,132), load(3,0,132)])
writes = [int(l.split()[1]) for l in burst if l.startswith('S ')]
assert writes[0] == int(next(l for l in burst if l.startswith('R ')).split()[1])
assert writes[1] == writes[0]+1
# JAL x1,+8 then RET to the break at PC 4.
execute([0x008000ef, BREAK, 0x00008067])
if sys.argv[1:]==['--trace']:
    print('\n'.join(trace))

# Same-bundle RAW, WAW and zero register. A retired producer must survive wrap.
execute([addi(1,0,9),addi(1,1,1),addi(0,1,7),addi(2,1,1)]*20)
# Static fall-through on a cold forward BEQ. The wrong path may neither
# consume a console key nor send a character, even when the branch waits.
for bad in [load(3,1,4),store(2,1,0),0xffffffff,0x00000073]:
    events = execute([0x100b7,load(2,0,128),0x00010663,bad,store(2,1,0),addi(5,0,8)])
    assert all(not l.startswith('S ') and ' 65540 ' not in l for l in events)
# A fault after a valid write must suppress all younger externally visible work.
for bad in [0xffffffff,0x73,load(1,0,2),store(3,0,1),0x0020006f,0x04000033,
            0x00003003,0x00003023,0x00001067]:
    events = execute([addi(1,0,17),store(1,0,128),bad,store(1,0,132)],True)
    assert len([l for l in events if l.startswith('S ')])==1
execute([0x100b7,load(2,1,8)],True)
execute([addi(1,0,13),0x000082e7,0xffffffff,addi(3,5,1)]) # JALR clears bit 0
execute([0x008002ef,0xffffffff,addi(1,5,3)]) # JAL link
execute([addi(2,0,13),store(2,0,128),0x0ff0000f,load(3,0,128)]) # FENCE
print('PASS: renaming, wrap, precise faults, redirects, FENCE and MMIO isolation')

for seed in range(12):
    rng = random.Random(seed)
    reg = lambda: rng.randrange(16)
    program = [0x00008fb7]  # x31 = 0x8000, disjoint from code
    for j in range(2000):
        kind = rng.randrange(10)
        d,a,b,f = reg(),reg(),reg(),rng.randrange(8)
        if kind < 4:
            alt = (1<<30) if f in (0,5) and rng.randrange(2) else 0
            w = alt | b<<20 | a<<15 | f<<12 | d<<7 | 51
        elif kind < 6:
            imm = rng.randrange(4096)
            if f in (1,5):
                imm = (imm&31) | (1024 if f==5 and rng.randrange(2) else 0)
            w = addi(d,a,imm) | f<<12
        elif kind == 6:
            f = rng.choice([0,1,2,4,5])
            w = load(d,31,rng.randrange(64) >> (f&3) << (f&3),f)
        elif kind == 7:
            f = rng.randrange(3)
            w = store(b,31,rng.randrange(64) >> f << f,f)
        elif kind == 8 and j<1999:
            w = b<<20 | a<<15 | rng.choice([0,1,4,5,6,7])<<12 | 8<<7 | 99
        else:
            w = rng.randrange(1<<20)<<12 | d<<7 | rng.choice([23,55])
        program.append(w)
    execute(program)
print('PASS: 12 seeded differential streams, 24,000 generated instructions')
print('Minesweeper winning replay matched',compare('game.bin',WIN),'retirements')
