# From C to RV32I machine code

Run `make example` from the repository root with Zig 0.13.0, Verilator 5.054, GNU binutils and a host C++ compiler. [example.sh](example.sh) builds, runs and checks [example.c](example.c). The two builds serve different processors. Verilator converts the hardware into C++ and the host compiler builds the simulator. Zig cross-compiles the example for the simulated 32-bit RISC-V CPU.

## 1. Generate assembly

```bash
mkdir -p build45/example
out=build45/example
cc=(python3 -m ziglang cc -target riscv32-freestanding -mcpu=generic_rv32 -O2 -g0)
"${cc[@]}" -S example.c -o "$out/example.s"
```

The compiler optimizes the C code, chooses RV32I operations and assigns registers. The `-S` flag stops at readable assembly. The integer argument and result use a0 (x10). See the [compiler listing](example.s).

```asm
plus7:
    addi a0, a0, 7
    ret
times5:
    slli a1, a0, 2
    add  a0, a1, a0
    ret
```

For plus7(35), the immediate adds 7 to produce 42. For times5(9), shifting 9 left two bits produces 36 in a1. Adding the original 9 gives 45. The base RV32I core lacks MUL. This constant multiplication works with a shift and add. Both functions use `ret`, shorthand for `jalr x0, 0(x1)`.

## 2. Assemble relocatable objects

```bash
"${cc[@]}" -c "$out/example.s" -o "$out/example.o"
"${cc[@]}" -c start.S -o "$out/start.o"
readelf -h -S -r "$out/start.o" "$out/example.o"
```

The assembler encodes operations and creates ELF objects with sections, symbols and relocations. In this build example.o is 1,020 bytes and start.o is 692 bytes. The call to play at offset 4 in start.o carries an R_RISCV_CALL_PLT relocation. The linker still has to find play. Capital S on start.S enables preprocessing.

## 3. Link at the reset address

```bash
"${cc[@]}" -nostdlib -Tlink.ld "$out/start.o" "$out/example.o" -o "$out/example.elf"
readelf -s -l "$out/example.elf"
```

[link.ld](link.ld) puts the startup section first at address zero. [start.S](start.S) sets sp to 0x10000, the top of the 64 KiB RAM, calls play and halts at EBREAK on return. The stack grows downward. The linked image places plus7 at 0x10, times5 at 0x18 and play at 0x24. The call at 0x04 resolves to AUIPC followed by JALR with a displacement of 32 bytes from 0x04. The 4,928-byte ELF includes metadata for debuggers and loaders.

## 4. Extract and inspect the binary

```bash
python3 -m ziglang objcopy -O binary "$out/example.elf" "$out/example.bin"
od -Ax -tx1 -v "$out/example.bin"
```

The flat file contains 100 bytes. Headers, symbol tables and relocation records are absent. The simulator loads it into zero-initialized RAM at address zero. This simple startup relies on the simulator to zero unused memory including BSS. On the little-endian host used here, each group of four successive bytes forms one 32-bit instruction.

| Byte offset | Bytes in memory | Instruction word | Assembly |
|---|---|---|---|
| 0x00 | 37 01 01 00 | 0x00010137 | lui sp, 16 |
| 0x10 | 13 05 75 00 | 0x00750513 | addi a0, a0, 7 |
| 0x14 | 67 80 00 00 | 0x00008067 | ret |
| 0x18 | 93 15 25 00 | 0x00251593 | slli a1, a0, 2 |
| 0x1c | 33 85 a5 00 | 0x00a58533 | add a0, a1, a0 |

For ADDI, immediate bits 31–20 contain 7, rs1 bits 19–15 contain 10, funct3 bits 14–12 are zero, rd bits 11–7 contain 10 and the opcode is 0x13. The encoding is `(7 << 20) | (10 << 15) | (10 << 7) | 0x13 = 0x00750513`.

## 5. Run the result

```bash
TRACE=1 obj_dir/Vcore '' "$out/example.bin"
python3 verify.py "$out/example.bin"
```

The simulator fetches at PC and PC+4. In the [captured output](example-output.txt), I means issue, R means retire, S means store and L means external read. Trace addresses and values are decimal.

| Store event | Meaning |
|---|---|
| S 17 4096 42 15 | Cycle 17 writes 42 to 0x1000 |
| S 25 4100 45 15 | Cycle 25 writes 45 to 0x1004 |

Mask 15 enables all four byte lanes. The two earlier stores save registers on the stack. The test checked both outputs and matched 24 retirements in 34 cycles. EBREAK stops simulation before retirement. The example fits in two function calls, so its IPC is not a workload benchmark.

The Minesweeper target combines compilation, assembly and linking into one compiler invocation for start.S and game.c. It then uses the same objcopy step to create game.bin. To inspect its intermediate instructions, substitute game.c for example.c in step 1.
