#!/usr/bin/env bash
# Run with make ppa45. Inputs: reproducible RTL simulations for both workloads.
#
# One gated implementation, two clock activity assumptions per workload.
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "$0")" && pwd)
cd "$ROOT"
mkdir -p build45
if [[ ! -s build45/ng.lib ]]; then
  curl -fLsS --retry 2 https://raw.githubusercontent.com/The-OpenROAD-Project/OpenROAD-flow-scripts/master/flow/platforms/nangate45/lib/NangateOpenCellLibrary_typical.lib -o build45/ng.tmp
  mv build45/ng.tmp build45/ng.lib
fi
echo '8d540a4d4cf6d09d27c87ad067857a9c0c2eeb023ab7a56e058cd3113db4e9b1  build45/ng.lib' | sha256sum -c -
replay=${STA_ONLY:-0}
if [[ $replay == 1 ]]; then
  for f in mapped.v gated-dhry.vcd gated-game.vcd gated-dhry.stdout gated-game.stdout; do
    test -s "build45/$f" || { echo "Missing replay file $f"; exit 1; }
  done
  grep -q 'MINESWEEPER CLEAR' build45/gated-game.stdout
  echo 'Replaying saved netlist and both traces without synthesis'
else
if ! ./obj_dir/Vcore CJQXabdefghiklmnoprstuvwy game.bin build45/game.tcl >build45/game.log 2>build45/game.txt; then
  echo 'baseline Minesweeper replay failed'
  cat build45/game.log build45/game.txt
  exit 1
fi
if ! grep -q 'MINESWEEPER CLEAR' build45/game.log; then
  echo 'baseline Minesweeper replay did not clear'
  cat build45/game.log build45/game.txt
  exit 1
fi
fi
cp check_sta.py integer.sv cache.sv core.sv synth45.ys abc.constr sta45.tcl build45/
cd build45
YOSYS_BIN=${YOSYS:-yosys}
STA_BIN=${STA:-sta}
VERILATOR_BIN=${VERILATOR:-verilator-cli}

if [[ $replay != 1 ]] && ! command -v "$YOSYS_BIN" >/dev/null; then
  echo "missing Yosys executable: $YOSYS_BIN"
  exit 127
fi
export MHZ=270 VCD_MHZ=270
# Match public ICG instance names, never transient Yosys wire IDs.
cat >clock_activity.py <<'PY'
import collections, re, sys
from pathlib import Path
work = sys.argv[1]
net = Path('mapped.v').read_text()
gates = {}
# Match only stable public Q nets, never auto-numbered Yosys temporaries.
q_pins = collections.defaultdict(list)
def canonical(s):
    return ''.join(s.lstrip('\\').split())
loads = collections.defaultdict(list)
for cell, name, ports in re.findall(r'^\s*(CLKGATE_X8|DFF\w*)\s+(\S+)\s*\(([^;]*)\);', net, re.M):
    pins = dict(re.findall(r'\.(\w+)\s*\(\s*([^()]+?)\s*\)', ports))
    if cell == 'CLKGATE_X8':
        assert pins['CK'] == 'clk' and name.isidentifier(), (name, pins)
        gates[name] = pins['GCK']
    else:
        q = canonical(pins.get('Q',''))
        if q and not re.match(r'^_\d+_', q):
            q_pins[q].append(name + '/Q')
        loads[pins['CK']].append(name + '/CK')
assert gates and len(gates) == net.count('CLKGATE_X8 ')
assert set(loads) - {'clk'} == set(gates.values()), 'unmatched gated clock network'
del net
ids, stack = {}, []
watch = collections.defaultdict(list)
values, last, high, toggles = {}, {}, collections.Counter(), collections.Counter()
now = 0
with open('gated-' + work + '.vcd') as f:
    for line in f:
        v = line.split()
        if not v: continue
        if v[0] == '$scope': stack.append(v[2])
        elif v[0] == '$upscope': stack.pop()
        elif v[0] == '$var' and stack:
            if stack[-1]=='core':
                root = canonical(v[4])
                width = int(v[2])
                rng = re.fullmatch(r'\[(\d+):(\d+)\]', v[5])
                left, right = map(int,rng.groups()) if rng else (width-1,0)
                for offset in range(width):
                    bit = right + offset * (1 if left>=right else -1)
                    netname = root if width==1 and root in q_pins else f'{root}[{bit}]'
                    for pin in q_pins.get(netname,()):
                        watch[v[3]].append((offset,pin))
            if v[4] == 'clk' and stack[-1] == 'core':
                ids['clk'] = v[3]
                scope = '/'.join(stack)
            if v[4] == 'GCK' and stack[-1] in gates: ids[stack[-1]] = v[3]
        elif v[0] == '$enddefinitions': break
    assert set(ids) == set(gates) | {'clk'}, (len(ids),len(gates),'missing GCK trace')
    count = dict.fromkeys(ids.values(),0)
    state = {}
    for line in f:
        if line[0]=='#':
            now = int(line[1:])
            continue
        if line[0] in '01b':
            bits, code = line[1:].split() if line[0]=='b' else (line[0],line[1:].strip())
            if code in watch:
                val = int(bits,2)
                prev = values.get(code)
                diff = -1 if prev is None else prev ^ val
                for offset,pin in watch[code]:
                    if diff & (1<<offset):
                        if prev is not None:
                            toggles[pin] += 1
                            if prev & (1<<offset): high[pin] += now-last[pin]
                        last[pin] = now
                values[code] = val
        if line[0] not in '01': continue
        k = line[1:].strip()
        if k in count:
            if k in state and state[k] != line[0]: count[k] += 1
            state[k] = line[0]
ref = count[ids['clk']]
assert ref > 0 and set(state)==set(count)
print('Measured Q outputs',len(last),'of',sum(map(len,loads.values())))
if work != 'test' and not last: sys.exit('No mapped register outputs matched')
with open(work+'-registers.tcl','w') as out:
    for code, entries in watch.items():
        for offset,pin in entries:
            if values[code] & (1<<offset): high[pin] += now-last[pin]
            print('set_power_activity -pins [get_pins',pin,'] -activity',2*toggles[pin]/ref,'-duty',high[pin]/now,file=out)
Path(work+'.scope').write_text(scope)
with open('gated-'+work+'.tcl','w') as a, open('full-'+work+'.tcl','w') as b:
    for name, wire in gates.items():
        ratio = count[ids[name]] / ref
        assert 0 <= ratio <= 1 and loads[wire]
        base = 'apply_clock ' + name + ' {' + ' '.join(loads[wire]) + '}'
        print(base, 2*ratio, ratio/2, file=a)
        print(base, 2, 0.5, file=b)
print(work, 'scope', scope, 'reference edges', ref, 'gates', len(gates))
PY
python3 -m py_compile clock_activity.py
if [[ $replay != 1 ]]; then
echo 'stage: gated synthesis'
 if ! "$YOSYS_BIN" -s synth45.ys >synth-gated.log 2>&1; then
  echo 'gated Yosys synthesis failed'
  cat synth-gated.log
  exit 1
fi
grep -E 'Number of cells|Chip area|sequential elements' synth-gated.log | tail -3

if ! command -v "$VERILATOR_BIN" >/dev/null; then
  echo "missing Verilator executable: $VERILATOR_BIN"
  exit 127
fi
echo 'stage: gated VCD simulator build'; if ! "$VERILATOR_BIN" --cc --exe -Wno-fatal --build -Wno-UNOPTFLAT --trace-vcd --trace-structs --output-split 10000 \
  --Mdir gate-vcd -j 2 --top-module core gated.v ../icg_model.sv "$ROOT/sim.cpp" >verilator-gated.log 2>&1; then
  echo 'gated Verilator build failed'
  cat verilator-gated.log
  exit 1
fi

run_vcd() {
  local name=$1 exe=$2 rom=$3 keys=$4
  if ! VCD_OUT="$PWD/$name.vcd" "$exe" "$keys" "$rom" /dev/null --region \
    >"$name.stdout" 2>"$name.stderr"; then
    echo "$name VCD replay failed"
    cat "$name.stdout" "$name.stderr"
    return 1
  fi
}

# RV32I power replay is separate from the RV32G IPC run.
echo 'stage: gated Minesweeper VCD'; if ! VCD_OUT="$PWD/gated-game.vcd" gate-vcd/Vcore CJQXabdefghiklmnoprstuvwy ../game.bin \
  >gated-game.stdout 2>gated-game.stderr; then
  echo 'gated Minesweeper replay failed'
  cat gated-game.stdout gated-game.stderr
  exit 1
fi
if ! grep -q 'MINESWEEPER CLEAR' gated-game.stdout; then
  echo 'gated Minesweeper replay did not clear'
  cat gated-game.stdout gated-game.stderr
  exit 1
fi
echo 'stage: short Dhrystone power trace'; if ! (cd .. && SIM=./obj_dir/Vcore DHRY_ITERS=100 DHRY_BUILD=dhry-power python3 dhrystone.py); then echo 'short Dhrystone build/replay failed'; exit 1; fi; run_vcd gated-dhry gate-vcd/Vcore dhry-power/dhry.bin ""
fi
test "$(cat gated-dhry.stdout)" = P
export NETLIST=mapped.v
for workload in dhry game; do
  export ACTIVITY_VCD="gated-$workload.vcd"
  test -s "$ACTIVITY_VCD"
  python3 clock_activity.py "$workload"
  export VCD_SCOPE="$(cat "$workload.scope")"
  for mode in gated full; do
    cat "$workload-registers.tcl" >> "$mode-$workload.tcl"
    export CLOCK_ACTIVITY="$mode-$workload.tcl"
    log="$mode-$workload-$MHZ.log"
    echo "stage: $mode $workload $MHZ MHz STA"
    "$STA_BIN" -no_init -exit sta45.tcl >"$log" 2>&1 || { tail -80 "$log"; exit 1; }
    if grep -E '^Error|^Warning' "$log" | grep -v '^Warning: There are 32 unconstrained endpoints.$'; then exit 1; fi
    if grep -q 'unconstrained endpoints' "$log"; then python3 check_sta.py "$log"; fi
    grep '^Clock annotation' "$log"
    grep -E '^worst slack|^Total ' "$log"
  done
  python3 - "$workload" "$MHZ" <<'PY' | tee "$workload-comparison.txt"
from pathlib import Path
import sys, math
work, freq = sys.argv[1:]
def power(mode):
    rows = [s.split() for s in Path(f'{mode}-{work}-{freq}.log').read_text().splitlines() if s.startswith('Total ')]
    assert len(rows)==1, rows
    internal, switching, leakage, total = map(float,rows[0][1:5])
    assert math.isfinite(total) and total>0
    print(work, mode, total*1000, 'mW', total*1e6/float(freq), 'mW/GHz')
    return internal+switching, total
a,x = power('gated')
b,y = power('full')
if Path('gated-'+work+'.tcl').read_text() != Path('full-'+work+'.tcl').read_text() and a==b:
    sys.exit('No dynamic power response to clock override. Inspect OpenSTA annotation.')
print('Same-netlist estimated savings (%)',100*(y-x)/y)
PY
done
