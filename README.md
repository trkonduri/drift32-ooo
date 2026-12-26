# Drift32-OOO

A 32-bit RV32I processor in SystemVerilog that can dispatch and retire two instructions per cycle. It runs the same bare-metal Minefield and Dhrystone programs as [Drift32](https://github.com/trkonduri/drift32).

## See instructions execute out of order

Run `python3 test.py --trace` after building. A load produces the first version of x1. The instruction at PC 4 needs that value, so it waits. PC 8 writes a new version of x1 and issues in cycle 3, one cycle ahead of PC 4. Both retire in program order in cycle 5. The final store writes 42 in cycle 8.

![Core schematic and cycle-by-cycle forwarding example](architecture.svg)

### How the core works

- Fetch reads two 32-bit words. Direct jumps use their encoded targets. Conditional branches use 32 two-bit counters and indirect jumps use eight tagged targets.
- Rename maps each destination to an eight-entry circular reorder buffer (ROB) slot. The second instruction sees the first instruction's new mapping. Register x0 always reads zero.
- Each of two integer banks selects its oldest ready instruction. A third scheduler handles the oldest memory operation. Up to three operations can issue when the queues have a backlog.
- **Forwarding** occurs at operand selection in [core.sv](core.sv). A source tag selects a completed ROB result before retirement. A pending load needs an extra cycle. Retirement releases matching source tags to use the committed register file.
- Retirement updates architectural state in order. A wrong next PC discards younger work at retirement. Stores drain only at the head. Console reads also wait for the head to avoid consuming input on a wrong path.

The model assumes 64 KiB of little-endian RAM with fixed latency and separate instruction and data ports. Word addresses 0x10000 and 0x10004 provide console output and input. Faults, ECALL and EBREAK halt at the head. There is no privileged mode, cache hierarchy, multiply extension or OS.

## Reproduce on Linux

Install Make, a C++ compiler and Python 3.12. In a virtual environment run

```sh
python3 -m pip install ziglang==0.13.0 verilator==5.54.0
make test
make play
make dhrystone
make ppa45
```

The last two targets need network access for hash-checked inputs. The 45 nm flow also needs curl, sha256sum, Yosys 0.52 with ABC and OpenSTA 2.0.17 as sta. Run make clean to remove generated outputs.

The tests cover six game replays, dependencies within a dispatch pair, ROB wraparound, wrong-path stores and input, precise faults and 24,000 generated instructions across 12 seeds. [The reference interpreter](verify.py) checks retired PCs, register results and memory effects. It matched 256,199 game retirements and 791,972 Dhrystone retirements including setup and validation.

## Simulation and 45 nm estimates

| Workload | Retired | Cycles | IPC | Five-stage IPC | mW at 300 MHz | mW/GHz |
|---|---:|---:|---:|---:|---:|---:|
| Minefield winning replay | 256,199 | 165,090 | 1.552 | 0.797 | 46.39 | 154.64 |
| Dhrystone, 1,000 iterations | 790,571 | 667,427 | 1.185 | 0.712 | 46.18 | 153.95 |

IPC counts retired instructions per simulated cycle. Dhrystone measures the loop between markers, excluding setup and validation. The [benchmark script](dhrystone.py) builds separate translation units at -O2 with built-ins disabled. The comparison uses the original Drift32 results for identical binaries. Fewer cycles alone do not establish a wall-clock speedup.

Yosys and ABC mapped the core to **58,085 µm²** of standard cells (about 72,789 NAND2 equivalents). Nangate45 typical at 1.1 V and 25 °C met setup at **312 MHz** and missed at 313 MHz. At 300 MHz setup slack was 134 ps and hold slack was 111 ps. Constraints include 200 ps I/O delays, 50 ps transitions, 100 ps setup uncertainty and 5 fF output loads.

OpenSTA propagates simulated activity from the 96 instruction and data input bits. Total power includes leakage. Divide mW by 0.300 GHz for the normalized figures. These pre-layout estimates exclude RAM, routed parasitics and the physical clock tree. They use input statistics rather than internal gate waveforms. See [report excerpts](results.txt).

## Design inspiration

Gerard Williams's Qualcomm Oryon talk at [Hot Chips 2024](https://www.hc2024.hotchips.org/) motivated the distributed scheduling and rename/retire organization. See the [session recording](https://www.youtube.com/watch?v=uC0Jpfy5uj8) and [technical coverage](https://chipsandcheese.com/p/hot-chips-2024-qualcomms-oryon-core). The two-wide front end, eight ROB slots, parity banks and recovery logic are independent choices for this educational RISC-V implementation.
