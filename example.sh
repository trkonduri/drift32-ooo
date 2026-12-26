#!/usr/bin/env bash
set -euo pipefail
out=build45/example
mkdir -p "$out"
cc=(python3 -m ziglang cc -target riscv32-freestanding -mcpu=generic_rv32 -O2 -g0)
"${cc[@]}" -S example.c -o "$out/example.s"
"${cc[@]}" -c "$out/example.s" -o "$out/example.o"
"${cc[@]}" -c start.S -o "$out/start.o"
"${cc[@]}" -nostdlib -Tlink.ld "$out/start.o" "$out/example.o" -o "$out/example.elf"
python3 -m ziglang objcopy -O binary "$out/example.elf" "$out/example.bin"
readelf -r "$out/start.o" "$out/example.o" > "$out/relocations.txt"
readelf -s "$out/example.elf" > "$out/symbols.txt"
od -Ax -tx1 -v "$out/example.bin" > "$out/bytes.txt"
TRACE=1 obj_dir/Vcore '' "$out/example.bin" 2>"$out/trace.txt"
grep -Eq '^S [0-9]+ 4096 42 15$' "$out/trace.txt"
grep -Eq '^S [0-9]+ 4100 45 15$' "$out/trace.txt"
cat "$out/bytes.txt" "$out/trace.txt"
python3 verify.py "$out/example.bin"
