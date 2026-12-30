# RUSH32-OOO · RV32G

The opt-in G configuration adds M, A, F, D, Zicsr and Zifencei to RV32I. Integer registers and addresses remain 32 bits. Floating-point registers hold 64 bits. The [RISC-V G encoding tables](https://docs.riscv.org/reference/isa/v20260120/unpriv/rv-32-64g.html) define the instruction groups.

## Build and run

Use the [Linux prerequisites](README.md#reproduce-on-linux) including Python 3.12, ziglang 0.13.0, Verilator 5.054 and libm. The default G simulator is in obj_dir. The separate build45/rv32g target remains available for the extension-specific demo.

```sh
make rv32g
make demo-g
make test-g
make dhrystone-g
make check-g
```

The default `make` target builds `obj_dir/Vcore` with the RV32G preprocessor define. The demo target builds `build45/rv32g/Vcore` and assembles [example_g.S](example_g.S). The structural check uses Yosys hierarchy, process lowering and check passes. To run another flat, little-endian image linked at address zero, use `./obj_dir/Vcore '' program.bin`. Use 32-bit instructions only. There is no C extension or OS. EBREAK ends a successful simulation.

## Execution and ordering

The [core](core.sv) continues to schedule base integer instructions out of order. When fetch encounters a G operation, it holds that instruction until the ROB is empty, then dispatches it alone. [g_unit.sv](g_unit.sv) reads committed operands and holds off younger dispatch until retirement. A branch on the wrong path cannot execute an extension store. G instructions appear in the retirement trace. The three ordinary issue channels report only base-pipeline operations.

| Group | Implementation |
|---|---|
| M | All eight RV32 multiply, high-product, divide and remainder forms. Includes zero divisors and signed overflow. |
| A | LR.W, SC.W and all nine word AMOs. One hart exclusively owns RAM. A store clears the reservation. An AMO holds the port across its read and write. Full serialization orders aq and rl. |
| F and D | A separate 32 × 64-bit file, NaN boxing for single precision, aligned memory transfers, add/subtract, multiply, divide, square root, four fused operations, sign injection, min/max, comparisons, classification, RV32 moves and conversions. |
| Zicsr | Six register and immediate operations for fflags, frm and fcsr. Unsupported CSR addresses trap. |
| Zifencei | Drains older work and fetches subsequent instructions again from unified RAM. The self-modifying test overwrites a future instruction with ADDI and checks that it executes. |

Extension memory operations use the 32-bit backing port directly. Writes also update the data cache through its committed store interface. FLD and FSD transfer the low word first and require eight-byte alignment. The implementation checks the full transfer before its first beat. The single-master model has no DMA snooping, multicore coherence or external reservation invalidation. It is unsuitable for sharing the RAM with another writer without an arbitration and reservation protocol.

[rv_fp.sv](rv_fp.sv) normalizes binary32 and binary64 operands, aligns the full significand product with the addend for FMA and rounds once. It supports RNE, RTZ, RDN, RUP, RMM and dynamic rounding through frm. Flag bits 4 through 0 accumulate invalid operation, division by zero, overflow, underflow and inexact results. Arithmetic uses integer RTL. Wide combinational multiply, division, normalization and square root make this a functional prototype. No G-build timing, area or power numbers have been established.

## Worked program

The compiled demo retires 23 instructions in 71 simulated cycles. See [the trace and test results](rv32g-results.txt).

| Event | Result |
|---|---|
| MUL and SW | Store 6 × 7 = 42 at 0x1000. |
| AMOADD.W | Return 42 in a3 and write 48 to RAM. |
| LR.W and SC.W | Increment 48 to 49. SC returns 0 for success. The following ordinary LW reads 49. |
| FMADD.D and FSQRT.D | Compute 6 × 7 + 7 = 49, then its square root, 7. |
| FSD and FLD | Transfer 7.0 as two 32-bit words at 0x1008 and 0x100c. |
| FCVT.S.D and FMUL.S | Convert to single precision and square 7 to get 49. |
| FSW, FLW and FCVT.W.S | Recover integer 49 in a7. The floating-point flags remain zero. |

## Verification and performance

[test_g.py](test_g.py) checks 672 M results against Python integers, 652 single and 653 double arithmetic results against host arithmetic and libm, plus directed atomic, exception, NaN, CSR, rounding, conversion and fence cases. These are regression tests, not a certification suite. The separate [interpreter](verify.py) covers RV32IM and checks the game and benchmark. It does not serve as a floating-point oracle.

| Dhrystone 2.1, 1,000 iterations | Retired in loop | Cycles | IPC |
|---|---:|---:|---:|
| RV32I baseline | 790,571 | 787,558 | 1.004 |
| Recompiled for RV32G | 753,024 | 780,163 | 0.965 |

The G binary uses hardware integer multiply and divide. It executes 4.75% fewer instructions and takes 0.94% fewer simulated cycles. This integer workload does not exercise floating point. The comparison uses different binaries and assumes no physical clock speed. The checker matched 754,423 G-binary retirements including initialization and validation. The existing RV32I Minesweeper win also matched all 256,199 retirements on the G build.
