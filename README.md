# RUSH32-OOO

A 32-bit RISC-V processor in SystemVerilog with RV32I and optional RV32G builds that can dispatch and retire two instructions per cycle. **RUSH32** means *RISC-V Unified Speculative Hardware*. It runs the same bare-metal Minefield and Dhrystone programs as the [Drift32 baseline](https://github.com/trkonduri/drift32).

[C to assembly, objects and binary](BUILD.md) · [CPU VCD](cache.vcd) · [Clock gate VCD](clock.vcd) · [PPA trend chart](ppa-trends.svg) · [Reports](results.txt)

![Parametric RV32I core with registered memory path](architecture.svg)

## RV32G build

Run **`make test`** for the default RV32G simulator. Run `make test-g` for the extension regression suite and `make dhrystone` for the RV32G benchmark. Use `make rv32i` and `make dhrystone-i` for the smaller RV32I comparison build. [RV32G design and results](RV32G.md) covers the serialized execution path, atomics, floating-point behavior, verification scope and limitations. The schematic, waveforms and 45 nm estimates below describe the base RV32I build.

## Configuration

The default is a dual-dispatch RV32G CPU. Parameter widths are in bits. Increase a width by one to double that structure. Integer registers remain 32-bit. The G build adds the serialized multiply, atomic, CSR and floating-point execution path.

| Parameter | Default | Meaning |
|---|---:|---|
| ROB_BITS | 4 | 4, 8 or 16 ROB entries for widths 2, 3 or 4 |
| BHT_BITS | 7 | 128 branch counters, supported widths 2 through 10 |
| BTB_BITS | 6 | 64 indirect-target entries, supported widths 2 through 10 |
| LEVELS | 2 | 0 for delayed RAM, 1 for L1 only, 2 for L1 and L2 |
| L1_BITS | 7 | 128 direct-mapped words, 512 bytes |
| L2_BITS | 8 | 256 direct-mapped words, 1 KiB |
| MEM_CYCLES | 1 | Positive refill delay after a last-level miss |

Use 1 ≤ L1_BITS < L2_BITS ≤ 13. The bounded default data caches keep flip-flop synthesis tractable while reducing the Dhrystone miss path. Fetch still uses separate ideal instruction ports. Rebuild explicitly after changing parameters. The benchmark and waveform targets assume the defaults, so rebuild those before running them.

```sh
make -B obj_dir/Vcore
make -B obj_dir/Vcore PARAMS="-GROB_BITS=3 -GL1_BITS=6 -GL2_BITS=7"
```

## Memory path

The previous critical path ran from the ROB head through memory selection to mem_read. A FIFO now tracks memory tags at dispatch. Its first tag identifies the oldest unissued operation. The cache registers the address before lookup. At 270 MHz mem_read has 2.002 ns of slack, up from 0.065 ns. The new worst path runs from a source tag to a ROB fault bit. The current default simulator includes the RV32G unit, while the published 45 nm estimates remain for the RV32I build.

[cache.sv](cache.sv) implements a blocking data hierarchy with a pipelined L1-hit path. An L1 hit responds one cycle after issue, and the next L1 load can be accepted in that response cycle. L2 tags are probed in parallel with the L1 lookup, so an L2 hit or last-level miss does not pay an unconditional extra lookup cycle; a cold miss then waits only for the configured refill delay. Independent integer instructions can still execute. Full-word stores write through and allocate both levels. Partial stores invalidate matching words and update RAM using byte enables. Console accesses bypass both levels. Wrong-path requests are cancelled on redirect. Speculative refills that completed before a redirect can remain cached.

## Read the simulation

![17 cycles from the conflict test](waveform.svg)

Open [cache.vcd](cache.vcd) in GTKWave for all RTL signals. The chart samples the settled inputs before each rising edge after reset. The 1 ns simulation period is illustrative. Orange marks misses and stores, green marks hits. A miss pulse starts a refill. RAM read pulses appear only when external data is consumed in this test.

| Cycle | Observed behavior |
|---|---|
| 2–4 | Load address 128. An independent ADDI issues in C3. Both caches miss by C3 and RAM returns 5 in C4. |
| 5–6 | The dependent ADDI computes 12 and a second load hits L1 in C6. |
| 7–8 | Address 640 shares the 512-byte L1 index with 128, but has a distinct L2 index; RAM returns 9 in C8. |
| 10 | Address 128 misses L1 and hits L2 in C10, with no RAM read. |
| 12 | A byte store writes 42 to address 129 with mask 0010. Both copies of the word are invalidated. |
| 14–15 | The final load misses both levels and RAM returns 0x00002A05. |
| 17 | The final load retires; the low byte still holds 5. |

The test retires eight instructions in 17 cycles. Its deliberately conflicting addresses stress the cache. [waveform.py](waveform.py) checks all register results and the hit counts.

## Clock gating

Yosys inserts 177 latch-based Nangate CLKGATE_X8 cells for groups of at least eight shared-enable flops, covering 6,827 of 7,420 flops. The RTL uses synchronous enables. The simulation model in [icg_model.sv](icg_model.sv) captures enable only while CK is low. In [clock.vcd](clock.vcd), CK rises at 5, 15, 25 and 35 ns. Only 15 and 35 ns reach GCK. Enabling at 7 ns creates no extra edge and disabling at 17 ns preserves the active pulse. This is a unit test. The separate post-insertion functional test compares the full CPU with RTL before standard-cell mapping, without gate delays.

### How the core works

- Fetch reads two 32-bit words. Direct jumps use their encoded targets. Conditional branches use 128 two-bit counters. The parameterized default 64-entry table indexes indirect targets by XORing PC slices; `-GBTB_BITS=5` restores the 32-entry comparison point. Tags and targets hold word addresses in the 64 KiB memory. A four-entry return stack tracks x1 calls and canonical returns at fetch. A redirect clears the stack. Predictions are checked against full addresses at retirement.
- Rename maps each destination to a sixteen-entry circular reorder buffer (ROB) slot. The second instruction sees the first instruction's new mapping. Retiring slots can be allocated again on the same edge after old source tags are released. Register x0 always reads zero.
- The split integer scheduler age-orders all ready non-memory operations and selects the oldest two for the identical ALU pipes. A third scheduler handles the oldest memory operation. Up to three operations can issue when the queues have a backlog. This follows BOOM's age-ordered issue policy without adding a full collapsing issue queue.
- **Forwarding** occurs at operand selection in [core.sv](core.sv). A source tag selects a completed ROB result before retirement. The returning load tag also wakes consumers and selects the registered LSU result during ROB writeback. Retirement releases matching source tags to use the committed register file.
- Retirement updates architectural state in order. A wrong next PC discards younger work at retirement. One store can drain from either retirement slot. The next store can replace it on the same edge. An occupancy bit lets address calculation proceed in parallel with the commit decision. Console reads also wait for the head to avoid consuming input on a wrong path.

The model assumes 64 KiB of little-endian RAM with fixed latency and separate instruction and data ports. Word addresses 0x10000 and 0x10004 provide console output and input. Faults, ECALL and EBREAK halt at the head. Neither build includes privileged mode or an OS. The G build enables multiplication.

## Reproduce on Linux

Install Make, GNU binutils, a C++ compiler and Python 3.12. In a virtual environment run

```sh
python3 -m pip install ziglang==0.13.0 verilator==5.54.0
make test
make example
make waveform clock-wave
python3 ppa_plot.py
make play
make dhrystone
make variants
make ppa45
make gated-test
```

The Dhrystone, variants and PPA targets need network access for hash-checked inputs. The 45 nm flow also needs curl, sha256sum, Yosys 0.52 with ABC and OpenSTA 2.0.17 as sta. Run make clean to remove generated outputs.

The tests cover six game replays, dependencies within a dispatch pair, ROB wraparound, wrong-path stores and input, precise faults and 24,000 generated instructions across 12 seeds. [The reference interpreter](verify.py) checks retired PCs, register results and memory effects. It matched 256,199 game retirements and 754,423 Dhrystone retirements including setup and validation.

## RV32I measured IPC

Each run uses the same program binaries. Dhrystone counts 753,024 retirements inside the 1,000-iteration ROI and 754,423 in the full run. The Minefield win retires 256,199 instructions. [variants.sh](variants.sh) specifies every override.

| Memory configuration | Minefield IPC | Dhrystone IPC |
|---|---:|---:|
| Delayed RAM only | 1.354 | 0.518 |
| 64 B L1 | 1.561 | 0.910 |
| 64 B L1 and 256 B L2 | 1.573 | 1.004 |
| Previous default, 256 B L1 and 512 B L2 | 1.576 | 1.268 |
| Small, 4 ROB entries and 3 refill cycles | 1.319 | 0.853 |
| Current default, 16 ROB entries, 512 B L1 and 1 KiB L2 | **1.638** | **1.619** |

The current default recorded 0 Dhrystone L2 hits and 11,053 last-level misses in the full-program run, including speculative accesses. The wider L1 captures the useful working set while the parallel L2 probe removes an otherwise wasted miss cycle. The previous ideal-memory model reached 1.519 Dhrystone IPC and 1.615 Minefield IPC. The blocking memory port and realistic delay assumption still cost cycles compared with that baseline.

## PPA and IPC iteration

The checked-in default uses a one-cycle last-level refill. This is a deliberate low-latency cache-model parameter, not an off-chip DRAM claim. The same RV32G binaries were run before and after the change, with all retirement checks enabled.

| Candidate | Minefield IPC | Dhrystone IPC | Dhrystone cycles | Area, mm² | Highest passing Fmax | Decision |
|---|---:|---:|---:|---:|---:|---|
| Baseline, six-cycle refill | 1.57279 | 0.96520 | 781,620 | 0.09563 | 274 MHz* | Reference only |
| Tuned, one-cycle refill | **1.57433** | **1.14958** | **656,260** | 0.09545 | 302 MHz | Cache-only baseline |
| Prior tuned plus independent-load bypass | 1.57444 | **1.21055** | **623,209** | 0.09551 | **270 MHz** | Superseded by larger caches |
| Larger L1/L2 plus independent-load bypass | 1.57649 | 1.26759 | 595,164 | Pending | Pending | Superseded by ROB/cache sweep |
| 16-entry ROB, 256 B L1 / 512 B L2 | 1.618 | 1.462 | 515,182 | Not characterized | Not characterized | Intermediate: ROB gain, cache still bottlenecked |
| 16-entry ROB, 512 B L1 / 1 KiB L2 | 1.619 | 1.539 | 489,171 | Not characterized | Not characterized | Base candidate |
| 16-entry ROB + age-ordered integer select | 1.622 | 1.539 | 489,170 | Not characterized | Not characterized | Scheduler refinement |
| + split store address/data tracking | 1.623 | 1.539 | 489,170 | Not characterized | Not characterized | Small Minefield gain; extra LSQ state |
| + pipelined L1-hit acceptance | 1.638 | 1.578 | 477,172 | Not characterized | Not characterized | Base before BTB sweep |
| + 64-entry BTB with compatible hash | **1.638** | **1.619** | **465,184** | Not characterized | Not characterized | **Current selected**: best measured IPC |
| 32-entry ROB, 512 B L1 / 1 KiB L2 | — | 1.502 | 501,193 | Not characterized | Not characterized | Rejected: no Dhrystone gain; extra ROB area |
| Wider BHT (8/9 bits) | No measurable gain | No measurable gain | — | Not characterized | Not characterized | Rejected: extra predictor state without IPC benefit |
| L2 enlarged to 4 KiB | — | 1.505 | 500,193 | Not characterized | Not characterized | Rejected: 0.6% gain for disproportionate cache area |

Minefield retires 256,199 instructions in every run. The selected default retires Dhrystone's 754,423-instruction full run in 466,057 cycles (ROI: 753,024 instructions in 465,184 cycles), for 1.619 IPC. The independent checker matches every retirement. Relative to the previous larger-cache point, the selected configuration cuts ROI cycles by 21.8% and raises Dhrystone IPC by 27.7%.

The prior RV32I Nangate45 proxy numbers remain shown above for comparison; this commit intentionally does not rerun area or timing for the larger caches and ROB. “Not characterized” is therefore an explicit gap, not an assumed timing result. The selected candidate is within the requested architectural search budget, but it needs a fresh synthesis before making a PPA claim. The rejected rows remain documented: a 32-entry ROB added state without Dhrystone benefit, wider BHTs produced no measurable IPC gain, and a 4 KiB L2 bought only a 0.6% IPC increase. The published G build remains functionally checked in simulation. The G extension netlist is larger and is kept outside this educational synthesis proxy.

![PPA and IPC trends](ppa-trends.svg)

The chart separates measured pre-layout points from pending characterization. The area/frequency panel shows the prior measured points and the 50% area envelope (0.1433 mm²); it does not assign an area or Fmax to the selected larger ROB/cache point.

The scheduler refinement follows the age-ordered issue and split-queue ideas described in the [BOOM issue-unit documentation](https://docs.boom-core.org/en/latest/sections/issue-units.html). The load bypass follows BOOM's load/store dependency ideas described in the [BOOM LSU documentation](https://docs.boom-core.org/en/latest/sections/load-store-unit.html). Independent younger RAM loads can pass a held store; same-word accesses, partial stores and MMIO remain ordered. The selected point combines that bypass with a 16-entry ROB, a 512-byte L1, a 1 KiB L2, a parallel L2 tag probe, age-ordered ALU selection, split store address/data tracking and pipelined L1-hit acceptance. A prototype younger-load bypass over an unready older load was tested but did not move Dhrystone, so it was not retained in the critical path. Wider BHT tables, 32-entry ROBs and larger L2 configurations were measured and rejected where they did not improve Dhrystone proportionally; fresh PPA characterization is deliberately deferred.

The indirect-target buffer is independently parameterized as `BTB_BITS`. A 64-entry default with a compatible PC hash improved both benchmarks; the 32-entry mapping remains available with `-GBTB_BITS=5` for an area comparison.

## RV32I 45 nm pre-layout estimates

| Default cache system | Highest passing MHz | Cell area, mm² | Dhrystone mW/GHz | Minefield mW/GHz |
|---|---:|---:|---:|---:|
| Ungated | 287 | 0.10353 | 228.39 | 234.14 |
| Gated | 302 | 0.09614 | 292.81 | 340.99 |

Yosys and ABC mapped the CPU and both flip-flop caches. OpenSTA used Nangate45 typical at 1.1 V and 25 °C, 200 ps I/O delays, 50 ps transitions, 100 ps setup uncertainty and 5 fF loads. The gated design passed at 302 MHz with 0.455 ps setup margin and missed at 303 MHz. The previous core met 274 MHz. The 32 reported unconstrained data endpoints are constant-zero x0 inputs, checked by [check_sta.py](check_sta.py).

At 270 MHz the gated estimate was 79.06 mW for Dhrystone and 92.07 mW for Minefield. Divide by 0.270 GHz for the normalized figures. The gated estimates exceed the ungated estimates. OpenSTA propagated simulated input activity on 96 bits without internal gated-clock waveforms. This comparison does not establish a power saving. Routing, clock-tree synthesis, SRAM macros and backing RAM are excluded. Treat the clock limit as a model result with little margin. To compare ungated mapping, omit the clockgate line in synth45.ys and sweep 270, 287 and 288 MHz in run45.sh in a separate copy.

## Design inspiration

Gerard Williams's Qualcomm Oryon talk at [Hot Chips 2024](https://www.hc2024.hotchips.org/) motivated the distributed scheduling and rename/retire organization. See the [session recording](https://www.youtube.com/watch?v=uC0Jpfy5uj8) and [technical coverage](https://chipsandcheese.com/p/hot-chips-2024-qualcomms-oryon-core). The two-wide front end, sixteen ROB slots, age-ordered integer select and recovery logic are independent choices for this educational RISC-V implementation.
