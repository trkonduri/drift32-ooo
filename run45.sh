#!/usr/bin/env bash
# Run with make ppa45. Inputs: reproducible RTL simulations for both workloads.
set -euo pipefail
mkdir -p build45
if [[ ! -s build45/ng.lib ]]; then
  curl -fLsS --retry 2 https://raw.githubusercontent.com/The-OpenROAD-Project/OpenROAD-flow-scripts/master/flow/platforms/nangate45/lib/NangateOpenCellLibrary_typical.lib -o build45/ng.tmp
  mv build45/ng.tmp build45/ng.lib
fi
echo '8d540a4d4cf6d09d27c87ad067857a9c0c2eeb023ab7a56e058cd3113db4e9b1  build45/ng.lib' | sha256sum -c -
./obj_dir/Vcore CJQXabdefghiklmnoprstuvwy game.bin build45/game.tcl >build45/game.log 2>build45/game.txt
grep -q 'MINESWEEPER CLEAR' build45/game.log
cp check_sta.py integer.sv cache.sv core.sv synth45.ys abc.constr sta45.tcl build45/
cd build45
yosys -s synth45.ys >synth.log 2>&1
grep -E 'Number of cells|Chip area|sequential elements' synth.log | tail -3
for workload in dhry game; do
  if [[ $workload == game ]]; then
    cp game.tcl activity.tcl
    cat game.txt
  else
    cp dhry/activity.tcl activity.tcl
    cat dhry/result.txt
  fi
  test "$(wc -l < activity.tcl)" = 96
  for MHZ in 270 302 303; do
    export MHZ
    log="$workload-$MHZ.log"
    sta -no_init -exit sta45.tcl >"$log" 2>&1
    if grep -E "^Error|^Warning" "$log" | grep -v "^Warning: There are 32 unconstrained endpoints.$"; then exit 1; fi
    if grep -q "unconstrained endpoints" "$log"; then python3 check_sta.py "$log"; fi
    echo "$workload at $MHZ MHz"
    grep -E '^worst slack|^Total ' "$log"
  done
done
