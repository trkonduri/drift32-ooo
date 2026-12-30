#!/usr/bin/env bash
set -euo pipefail
mkdir -p build45
for spec in "default " "one -GLEVELS=1" "none -GLEVELS=0" "small -GROB_BITS=2 -GBHT_BITS=5 -GL1_BITS=3 -GL2_BITS=5 -GMEM_CYCLES=3" "large -GROB_BITS=4 -GBHT_BITS=8 -GL1_BITS=5 -GL2_BITS=7"; do
set -- $spec; n=$1; shift
"${VERILATOR:-verilator-cli}" --cc --exe --build --assert -j 3 --Mdir build45/$n --top-module core "$@" core.sv cache.sv integer.sv "$PWD/sim.cpp" >build45/compile-$n 2>&1
echo "$n"
build45/$n/Vcore CJQXabdefghiklmnoprstuvwy game.bin >build45/$n.game
 grep -q "MINESWEEPER CLEAR" build45/$n.game
build45/$n/Vcore '' build45/dhry/dhry.bin build45/$n.act --region >/dev/null
 SIM=build45/$n/Vcore python3 verify.py build45/dhry/dhry.bin
done
