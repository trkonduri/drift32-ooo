#!/usr/bin/env bash
# Run with make ppa45. Inputs: reproducible RTL simulations for both workloads.
#
# Power is intentionally measured from gate-level VCDs for both variants. The
# previous flow only propagated 96 top-level input activities, which made a
# gated clock look as if it still toggled and could report more power for the
# gated design than for the ungated one.
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "$0")" && pwd)
cd "$ROOT"
mkdir -p build45
if [[ ! -s build45/ng.lib ]]; then
  curl -fLsS --retry 2 https://raw.githubusercontent.com/The-OpenROAD-Project/OpenROAD-flow-scripts/master/flow/platforms/nangate45/lib/NangateOpenCellLibrary_typical.lib -o build45/ng.tmp
  mv build45/ng.tmp build45/ng.lib
fi
echo '8d540a4d4cf6d09d27c87ad067857a9c0c2eeb023ab7a56e058cd3113db4e9b1  build45/ng.lib' | sha256sum -c -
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
cp check_sta.py integer.sv cache.sv core.sv synth45.ys synth45_ungated.ys abc.constr sta45.tcl build45/
cd build45
YOSYS_BIN=${YOSYS:-yosys}
STA_BIN=${STA:-sta}
VERILATOR_BIN=${VERILATOR:-verilator-cli}

if ! command -v "$YOSYS_BIN" >/dev/null; then
  echo "missing Yosys executable: $YOSYS_BIN"
  exit 127
fi
# Reuse identical flattened RV32I logic before the variants diverge.
diff <(head -n 3 synth45.ys) <(head -n 3 synth45_ungated.ys)
grep -q '^synth .* -noabc$' synth45.ys
sed -i '3a write_rtlil common.il' synth45.ys
sed -i '1,3d' synth45_ungated.ys
sed -i '1i read_rtlil common.il' synth45_ungated.ys
echo 'stage: gated synthesis'
 if ! "$YOSYS_BIN" -s synth45.ys >synth-gated.log 2>&1; then
  echo 'gated Yosys synthesis failed'
  cat synth-gated.log
  exit 1
fi
echo 'stage: ungated synthesis'; if ! "$YOSYS_BIN" -s synth45_ungated.ys >synth-ungated.log 2>&1; then
  echo 'ungated Yosys synthesis failed'
  cat synth-ungated.log
  exit 1
fi
grep -E 'Number of cells|Chip area|sequential elements' synth-gated.log | tail -3
grep -E 'Number of cells|Chip area|sequential elements' synth-ungated.log | tail -3

# The simulator uses the post-clock-gate RTL netlist (gated.v/ungated.v), while
# STA uses the corresponding standard-cell mapped netlist. Yosys preserves the
# gate-generated signal names, so read_vcd can annotate the mapped design,
# including the GCK nets. This avoids pretending that a pre-mapping RTL VCD is
# a top-level-only measurement.
if ! command -v "$VERILATOR_BIN" >/dev/null; then
  echo "missing Verilator executable: $VERILATOR_BIN"
  exit 127
fi
echo 'stage: gated VCD simulator build'; if ! "$VERILATOR_BIN" --cc --exe -Wno-fatal --build -Wno-UNOPTFLAT --trace-vcd --trace-structs \
  --Mdir gate-vcd -j 4 --top-module core gated.v ../icg_model.sv "$ROOT/sim.cpp" >verilator-gated.log 2>&1; then
  echo 'gated Verilator build failed'
  cat verilator-gated.log
  exit 1
fi
echo 'stage: ungated VCD simulator build'; if ! "$VERILATOR_BIN" --cc --exe -Wno-fatal --build --trace-vcd --trace-structs \
  --Mdir ungated-vcd -j 4 --top-module core ungated.v "$ROOT/sim.cpp" >verilator-ungated.log 2>&1; then
  echo 'ungated Verilator build failed'
  cat verilator-ungated.log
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
echo 'stage: ungated Minesweeper VCD'; if ! VCD_OUT="$PWD/ungated-game.vcd" ungated-vcd/Vcore CJQXabdefghiklmnoprstuvwy ../game.bin \
  >ungated-game.stdout 2>ungated-game.stderr; then
  echo 'ungated Minesweeper replay failed'
  cat ungated-game.stdout ungated-game.stderr
  exit 1
fi
if ! grep -q 'MINESWEEPER CLEAR' gated-game.stdout; then
  echo 'gated Minesweeper replay did not clear'
  cat gated-game.stdout gated-game.stderr
  exit 1
fi
if ! grep -q 'MINESWEEPER CLEAR' ungated-game.stdout; then
  echo 'ungated Minesweeper replay did not clear'
  cat ungated-game.stdout ungated-game.stderr
  exit 1
fi
echo 'stage: short Dhrystone power trace'; if ! (cd .. && SIM=./obj_dir/Vcore DHRY_ITERS=100 DHRY_BUILD=dhry-power python3 dhrystone.py); then echo 'short Dhrystone build/replay failed'; exit 1; fi; run_vcd gated-dhry gate-vcd/Vcore dhry-power/dhry.bin ""
run_vcd ungated-dhry ungated-vcd/Vcore dhry-power/dhry.bin ""
test "$(cat gated-dhry.stdout)" = P
test "$(cat ungated-dhry.stdout)" = P

for design in gated ungated; do
  if [[ $design == gated ]]; then
    netlist=mapped.v
  else
    netlist=mapped-ungated.v
  fi
  for workload in dhry game; do
    if [[ $workload == game ]]; then
      cp game.tcl activity.tcl
      cat game.txt
    else
      cp dhry-power/activity.tcl activity.tcl
      
    fi
    test "$(wc -l < activity.tcl)" = 96; vcd="$design-$workload.vcd"; for MHZ in 270; do echo "stage: $design $workload $MHZ MHz STA";
    
    
      export MHZ NETLIST=$netlist ACTIVITY_VCD=$vcd VCD_SCOPE=TOP/core
      log="$design-$workload-$MHZ.log"
      "$STA_BIN" -no_init -exit sta45.tcl >"$log" 2>&1 || { tail -80 "$log"; exit 1; }
      if grep -E "^Error|^Warning" "$log" | grep -v "^Warning: There are 32 unconstrained endpoints.$"; then exit 1; fi
      if grep -q "unconstrained endpoints" "$log"; then python3 check_sta.py "$log"; fi
      echo "$design $workload at $MHZ MHz"
      grep -E '^worst slack|^Total ' "$log"
    done
  done
done
