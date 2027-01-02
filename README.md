# RUSH32-OOO

## 45 nm PPA tracker

[![45 nm PPA on main](https://github.com/trkonduri/rush32-ooo/actions/workflows/ppa45.yml/badge.svg?branch=main)](https://github.com/trkonduri/rush32-ooo/actions/workflows/ppa45.yml?query=branch%3Amain) · [Latest runs and live logs](https://github.com/trkonduri/rush32-ooo/actions/workflows/ppa45.yml?query=branch%3Amain)

Open the newest run and select **ppa45** for the active step, elapsed time and log. The badge updates through GitHub and may lag behind the run list.

### [Run #22](https://github.com/trkonduri/rush32-ooo/actions/runs/53224500777) · Five-wide parallel issue

**Setup failed at 270 MHz. Hold passed.** The [workflow](https://github.com/trkonduri/rush32-ooo/actions/runs/53224500777/job/164822753704) completed in 1 h 47 min on commit [f120567](https://github.com/trkonduri/rush32-ooo/commit/f120567). All four [OpenSTA reports](https://github.com/trkonduri/rush32-ooo/actions/runs/53224500777/artifacts/18441025277) agree on timing. The default remains `BYPASS_DEPTH=5`.

| Metric | Baseline (#18/#21) | Parallel issue (#22) | Change |
| --- | ---: | ---: | ---: |
| RV32I setup slack at 270 MHz | −21.506277 ns | −3.752298 ns | +17.753979 ns |
| RV32I hold slack at 270 MHz | +0.081956 ns | +0.081954 ns | −0.000002 ns |
| Nangate45 mapped cell area | 1.145463 mm² | 1.110367 mm² | −3.06% |
| RV32G Dhrystone IPC | 2.73705 | 2.65957 | −2.83% |

OpenSTA reports a failing register path from `_1506766_` to `_1486825_` and 14 max-slew violations. Subtracting setup slack from the 3.704 ns budget gives a **7.456 ns implied period** (about 134.12 MHz, up from 39.67 MHz). These are single-cycle pre-layout estimates. Neither frequency has been verified by a passing STA run. The RV32I estimate exceeds the 2.91% frequency gain needed to offset the RV32G IPC loss, but the different builds prevent a measured throughput claim.

| RV32I workload | Gated mW | Full clock mW | Gated mW/GHz | Full clock mW/GHz | Savings vs full clock |
| --- | ---: | ---: | ---: | ---: | ---: |
| Dhrystone | 171.69 | 297.93 | 635.90 | 1,103.43 | 42.37% |
| Minesweeper | 139.25 | 265.68 | 515.73 | 983.98 | 47.59% |

These are OpenSTA estimates at the 270 MHz target on one mapped netlist. Gated power fell 7.68% on Dhrystone and 8.88% on Minesweeper compared with the gated baseline.

To reproduce, select **Five-wide parallel issue without ALU chaining** in the 45 nm workflow. The build sets `BYPASS_DEPTH=0` for RTL and mapping, ranks ready ROB entries by age in parallel and removes same-cycle ALU-to-ALU and ALU-to-LSU forwarding. The RV32G Dhrystone test passed 1,000 iterations and matched all 754,423 retirements. The measured region retired 753,024 instructions in 283,137 cycles.

### Baseline with same-cycle forwarding

**[Run #21](https://github.com/trkonduri/rush32-ooo/actions/runs/53218133817) · [c6e3d65](https://github.com/trkonduri/rush32-ooo/commit/c6e3d65) · OpenSTA replay passed in 12 min 5 s**

**Timing failed at 270 MHz** with −21.506 ns worst setup slack. The estimates below use that target frequency. They do not establish a working 270 MHz operating point.

| RV32I workload | Gated mW | Full clock mW | Gated mW/GHz | Full clock mW/GHz | Total power saved |
| --- | ---: | ---: | ---: | ---: | ---: |
| Dhrystone | 185.98 | 312.18 | 688.83 | 1,156.23 | 40.42% |
| Minesweeper | 152.81 | 279.00 | 565.97 | 1,033.34 | 45.23% |

Both cases reuse [run #18](https://github.com/trkonduri/rush32-ooo/actions/runs/53133328657)'s mapped Nangate45 netlist and workload traces. The full-clock estimate overrides output and sink clock activity on the same implementation. The clock gates remain in the design. Both traces matched 61,665 of 61,687 register outputs, 1,707 gates and 53,619 gated clock sinks. The workflow allows up to 250 OpenSTA propagation passes with the original convergence tolerance.

The separate RV32G RTL Dhrystone run passed 1,000 iterations at **2.73705 IPC**. [Power reports and logs](https://github.com/trkonduri/rush32-ooo/actions/runs/53218133817#artifacts)

A 32-bit RISC-V processor in SystemVerilog with RV32I and optional RV32G builds. The default RUSH32 configuration is a five-wide out-of-order core with five integer pipes, one LSU, a 32-entry ROB and parameterized L1/L2 caches. **RUSH32** means *RISC-V Unified Speculative Hardware*. It runs a bare-metal Minesweeper program and Dhrystone, using the [Drift32 baseline](https://github.com/trkonduri/drift32) as the functional reference.

[Play Minesweeper in a browser](https://trkonduri.github.io/rush32-ooo/) · [C to assembly, objects and binary](BUILD.md) · [CPU VCD](cache.vcd) · [Clock gate VCD](clock.vcd) · [PPA trend chart](ppa-trends.svg) · [Reports](results.txt)

![Parametric RV32I core with registered memory path](architecture.svg)

The browser game is a dependency-free mirror of [game.c](game.c): a 5×5 board with four fixed hazards, left-click reveal, right-click flag and the same zero-sector flood reveal. The hardware version remains available through `make play`.

## RV32G build

Run **`make test`** for the default RV32G simulator. Run `make test-g` for the extension regression suite and `make dhrystone` for the RV32G benchmark. Use `make rv32i` and `make dhrystone-i` for the smaller RV32I comparison build. [RV32G design and results](RV32G.md) covers the serialized execution path, atomics, floating-point behavior, verification scope and limitations. The schematic, waveforms and 45 nm estimates below describe the base RV32I build.

## Configuration

The default is a five-wide RV32G CPU. `WIDTH` controls the number of rename, integer-issue and retirement lanes (1–5); the external fetch and writeback interface is sized for the five-wide maximum. Parameter widths are in bits. Integer registers remain 32-bit. The G build adds the serialized multiply, atomic, CSR and floating-point execution path.

| Parameter | Default | Meaning |
|---|---:|---|
| WIDTH | 5 | One to five rename, integer issue and retirement lanes |
| ROB_BITS | 5 | 2^ROB_BITS entries; default 32 (up to 64 supported) |
| BHT_BITS | 7 | 128 branch counters, supported widths 2 through 10 |
| BTB_BITS | 6 | 64 indirect-target entries, supported widths 2 through 10 |
| LEVELS | 2 | 0 for delayed RAM, 1 for L1 only, 2 for L1 and L2 |
| L1_BITS | 8 | 256 direct-mapped words, 1 KiB of data |
| L2_BITS | 10 | 1,024 direct-mapped words, 4 KiB of data |
| MEM_CYCLES | 1 | Positive refill delay after a last-level miss |
| BYPASS_DEPTH | 5 | Maximum number of earlier ALU issue lanes that may feed same-cycle bypass |

Use 1 ≤ L1_BITS < L2_BITS ≤ 13. The bounded default data caches keep flip-flop synthesis tractable while reducing the Dhrystone miss path. Fetch still uses separate ideal instruction ports. Rebuild explicitly after changing parameters. The benchmark and waveform targets assume the defaults, so rebuild those before running them.

```sh
make -B obj_dir/Vcore
make -B obj_dir/Vcore PARAMS="-GROB_BITS=3 -GL1_BITS=6 -GL2_BITS=7"
```

## Memory path

The previous critical path ran from the ROB head through memory selection to mem_read. A FIFO now tracks memory tags at dispatch. Its first tag identifies the oldest unissued operation. The cache registers the address before lookup. At 270 MHz mem_read has 2.002 ns of slack, up from 0.065 ns. The new worst path runs from a source tag to a ROB fault bit. The current default simulator includes the RV32G unit, while the published 45 nm estimates remain for the RV32I build.

[cache.sv](cache.sv) implements a blocking data hierarchy with a pipelined L1-hit path. An L1 hit responds one cycle after issue, and the next L1 load can be accepted in that response cycle. L2 tags are probed in parallel with the L1 lookup. With the checked-in one-cycle refill model, a cold miss launches its RAM read immediately after the failed parallel probe instead of spending an empty REFILL cycle. Independent integer instructions can still execute. Full-word stores write through and allocate both levels. Partial stores merge their byte lanes into matching valid cache words and update RAM with byte enables; non-resident partial stores remain write-through without fabricating unknown bytes. Console accesses bypass both levels. Wrong-path requests are cancelled on redirect. Speculative refills that completed before a redirect can remain cached.

## Read the simulation

![13 cycles from the conflict test](waveform.svg)

Open [cache.vcd](cache.vcd) in GTKWave for all RTL signals. The chart samples the settled inputs before each rising edge after reset. The 1 ns simulation period is illustrative. Orange marks misses and stores, green marks hits. A miss pulse starts a refill. RAM read pulses appear only when external data is consumed in this test.

| Cycle | Observed behavior |
|---|---|
| 2–3 | Load address 128. An independent ADDI issues in C2. RAM returns 5 in C3. |
| 4–5 | The dependent ADDI computes 12 and a second load hits L1 in C5. |
| 6 | Address 1152 shares the 1 KiB L1 index with 128, but has a distinct 4 KiB L2 index; RAM returns 9 in C6. |
| 8 | Address 128 misses L1 and hits L2 in C8, with no RAM read. |
| 10 | A byte store writes 42 to address 129 with mask 0010. Both valid cache copies merge the byte lane. |
| 12–13 | The final load hits the merged L1 word (0x00002A05) and retires in C13 without another RAM read. |

The test retires eight instructions in 13 cycles. Its deliberately conflicting addresses stress the cache. [waveform.py](waveform.py) checks all register results and the hit counts.

## Clock gating

Yosys inserts 177 latch-based Nangate CLKGATE_X8 cells for groups of at least eight shared-enable flops, covering 6,827 of 7,420 flops. The RTL uses synchronous enables. The simulation model in [icg_model.sv](icg_model.sv) captures enable only while CK is low. In [clock.vcd](clock.vcd), CK rises at 5, 15, 25 and 35 ns. Only 15 and 35 ns reach GCK. Enabling at 7 ns creates no extra edge and disabling at 17 ns preserves the active pulse. This is a unit test. The separate post-insertion functional test compares the full CPU with RTL before standard-cell mapping, without gate delays.

### How the core works

- Fetch reads five 32-bit words. Direct jumps use their encoded targets. Conditional branches use 128 two-bit counters plus a small loop-exit predictor for stable backward loops. The parameterized default 64-entry table indexes indirect targets by XORing PC slices; `-GBTB_BITS=5` restores the 32-entry comparison point. Tags and targets hold word addresses in the 64 KiB memory. A four-entry return stack tracks x1 calls and canonical returns at fetch. A redirect clears the stack. Predictions are checked against full addresses at retirement.
- Rename maps each destination to a 32-entry circular reorder buffer (ROB) slot by default. Each later instruction in a fetch bundle sees the older lanes' new mappings. Retiring slots can be allocated again on the same edge after old source tags are released. Register x0 always reads zero.
- The split integer scheduler age-orders all ready non-memory operations and selects up to five for the identical ALU pipes. A separate scheduler handles one oldest memory operation through the LSU. Earlier selected ALU lanes can feed later selected lanes and the LSU's address/data operands through a bounded same-cycle bypass (`BYPASS_DEPTH`). A cache response also wakes dependent ALU and LSU operations in the same settled cycle. This follows BOOM's age-ordered issue policy without adding a full collapsing issue queue; measured IPC remains workload-dependent because the single LSU and in-order commit window can be the bottleneck.
- **Forwarding** occurs at operand selection in [core.sv](core.sv). A source tag selects a completed ROB result before retirement, an older selected ALU result in the same issue bundle, or the settled cache response in the current response cycle. The returning load tag wakes consumers and selects the LSU result without an extra register-copy bubble; the head can retire that forwarded load without waiting for a second done-bit cycle. Retirement releases matching source tags to use the committed register file.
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

The tests cover six game replays, dependencies within a dispatch bundle, ROB wraparound, wrong-path stores and input, precise faults and 24,000 generated instructions across 12 seeds. [The reference interpreter](verify.py) checks retired PCs, register results and memory effects. It matched 256,205 Minesweeper retirements and 754,423 Dhrystone retirements including setup and validation.

## RV32I measured IPC

Each run uses the same program binaries. Dhrystone counts 753,024 retirements inside the 1,000-iteration ROI and 754,423 in the full run. The Minesweeper win retires 256,205 instructions with the current banner. [variants.sh](variants.sh) specifies every override.

| Memory configuration | Minesweeper IPC | Dhrystone IPC |
|---|---:|---:|
| Delayed RAM only | 1.354 | 0.518 |
| 64 B L1 | 1.561 | 0.910 |
| 64 B L1 and 256 B L2 | 1.573 | 1.004 |
| Previous default, 256 B L1 and 512 B L2 | 1.576 | 1.268 |
| Small, 4 ROB entries and 3 refill cycles | 1.319 | 0.853 |
| Previous two-wide default, 16 ROB entries, 512 B L1 and 1 KiB L2 | 1.638 | 1.619 |
| Current optimized five-wide default, 32 ROB entries, 1 KiB L1 and 4 KiB L2 | **3.383** | **2.737** |

The current optimized run records 1,000 Dhrystone L2 hits and 31 last-level misses in the ROI, including speculative accesses. It retires 256,205 Minesweeper instructions in 75,733 cycles (3.38300 IPC) and 753,024 Dhrystone ROI instructions in 275,122 cycles (2.73705 IPC). Five-wide is an issue/retirement capacity, not a promise of five retired instructions per cycle: the single LSU, in-order commit window and dependency-heavy Dhrystone loop remain the limiting factors.

## PPA and IPC iteration

The checked-in default uses a one-cycle last-level refill. This is a deliberate low-latency cache-model parameter, not an off-chip DRAM claim. The same RV32G binaries were run before and after the change, with all retirement checks enabled.

| Candidate | Minesweeper IPC | Dhrystone IPC | Dhrystone cycles | Area, mm² | Highest passing Fmax | Decision |
|---|---:|---:|---:|---:|---:|---|
| Baseline, six-cycle refill | 1.57279 | 0.96520 | 781,620 | 0.09563 | 274 MHz* | Reference only |
| Tuned, one-cycle refill | **1.57433** | **1.14958** | **656,260** | 0.09545 | 302 MHz | Cache-only baseline |
| Prior tuned plus independent-load bypass | 1.57444 | **1.21055** | **623,209** | 0.09551 | **270 MHz** | Superseded by larger caches |
| Larger L1/L2 plus independent-load bypass | 1.57649 | 1.26759 | 595,164 | Pending | Pending | Superseded by ROB/cache sweep |
| 16-entry ROB, 256 B L1 / 512 B L2 | 1.618 | 1.462 | 515,182 | Not characterized | Not characterized | Intermediate: ROB gain, cache still bottlenecked |
| 16-entry ROB, 512 B L1 / 1 KiB L2 | 1.619 | 1.539 | 489,171 | Not characterized | Not characterized | Base candidate |
| 16-entry ROB + age-ordered integer select | 1.622 | 1.539 | 489,170 | Not characterized | Not characterized | Scheduler refinement |
| + split store address/data tracking | 1.623 | 1.539 | 489,170 | Not characterized | Not characterized | Small Minesweeper gain; extra LSQ state |
| + pipelined L1-hit acceptance | 1.638 | 1.578 | 477,172 | Not characterized | Not characterized | Base before BTB sweep |
| + 64-entry BTB with compatible hash | **1.638** | **1.619** | **465,184** | Not characterized | Not characterized | Historical two-wide best |
| 32-entry ROB, 512 B L1 / 1 KiB L2 | — | 1.502 | 501,193 | Not characterized | Not characterized | Rejected: no Dhrystone gain; extra ROB area |
| Five-wide, 32-entry ROB, 1 KiB L1 / 4 KiB L2 | 2.651 | 1.575 | 478,131 | Not characterized | Not characterized | Previous selected point |
| Store-overlap + early load retirement + fast one-cycle miss | 2.669 | 1.992 | 378,109 | Not characterized | Not characterized | Accepted: removes LSU/store and load-commit bubbles |
| Same-cycle ALU bypass, depth 1 | 3.029 | 2.002 | 376,103 | Not characterized | Not characterized | Measured tradeoff |
| Same-cycle ALU bypass, depth 2 | 3.113 | 2.018 | 373,102 | Not characterized | Not characterized | Measured tradeoff |
| Same-cycle ALU bypass, depth 3 | 3.133 | 2.018 | 373,100 | Not characterized | Not characterized | Timing-balanced candidate |
| Same-cycle ALU bypass, depth 5 (`BYPASS_DEPTH=5`) | **3.142** | **2.018** | **373,100** | **Pending** | **Pending** | Intermediate bypass milestone |
| Same-cycle ALU→LSU operand bypass | 3.192 | 2.605 | 289,112 | Pending | Pending | Accepted: removes address/data dependency bubble |
| Partial-store cache-line merge | 3.192 | 2.679 | 281,120 | Pending | Pending | Accepted: avoids repeated string-store refills |
| Loop-exit predictor | **3.383** | **2.737** | **275,122** | 1.145463 (RV32I) | 270 MHz failed | **Current selected**: fewer loop-exit redirects |
| Five-wide, 64-entry ROB, 1 KiB L1 / 4 KiB L2 | 2.651 | 1.575 | 478,131 | Not characterized | Not characterized | Rejected: no cycle gain for extra ROB state |
| Wider BHT (8/9 bits) | No measurable gain | No measurable gain | — | Not characterized | Not characterized | Rejected: extra predictor state without IPC benefit |
| L2 enlarged to 4 KiB, prior two-wide point | — | 1.505 | 500,193 | Not characterized | Not characterized | Historical: small gain before five-wide retuning |

Minesweeper retires 256,205 instructions in the current run. The optimized five-wide selected default retires Dhrystone's 754,423-instruction full run in 275,711 cycles (ROI: 753,024 instructions in 275,122 cycles), for 2.73693 full-run IPC and 2.73705 ROI IPC. The independent checker matches every retirement. Relative to the previous five-wide point, the selected changes reduce Dhrystone ROI cycles by 41.4% and raise Minesweeper IPC by 27.6%. The single LSU and in-order commit window still prevent sustained 5 IPC.

Physical results cover the RV32I proxy only. The mapped baseline exceeds the historical 0.1433 mm² budget. Pending cells indicate missing measurements for individual intermediate versions. Rejected experiments included 8/16 KiB L2 variants (no cycle change), a 64-entry ROB (no cycle change), a retired global-history gshare predictor (615,069 cycles and 100,020 redirects), and full-word store-to-load forwarding (no Dhrystone cycle change). The published G build remains functionally checked in simulation. The G extension netlist is larger and is kept outside this educational synthesis proxy.

![PPA and IPC trends](ppa-trends.svg?v=5ff0dd3)

Each dot represents one configuration in table order. Gaps indicate missing runs. The lower panels use the mapped RV32I baseline from runs #18 and #21. At 270 MHz the period budget is 3.704 ns. Subtracting setup slack of −21.506 ns gives an implied period of 25.210 ns (about 39.67 MHz for a single-cycle path). This estimate needs a new STA check at that period. Worst hold slack was +0.082 ns.

The scheduler refinement follows the age-ordered issue and split-queue ideas described in the [BOOM issue-unit documentation](https://docs.boom-core.org/en/latest/sections/issue-units.html). The load bypass follows BOOM's load/store dependency ideas described in the [BOOM LSU documentation](https://docs.boom-core.org/en/latest/sections/load-store-unit.html). Independent younger RAM loads can pass a held store; same-word accesses, partial stores and MMIO remain ordered. The selected point combines that bypass with a 32-entry ROB, a 1 KiB L1, a 4 KiB L2, a parallel L2 tag probe, fast one-cycle cold-miss launch, age-ordered ALU selection, bounded same-cycle ALU/LSU bypass (`BYPASS_DEPTH=5`), same-cycle cache-response wakeup, partial-store line merging, a loop-exit predictor, split store address/data tracking and early load retirement. A prototype younger-load bypass over an unready older load was tested but did not move Dhrystone, so it was not retained in the critical path. Wider BHT tables, a 64-entry ROB and larger caches were measured without a Dhrystone cycle improvement; fresh PPA characterization is deliberately deferred.

The indirect-target buffer is independently parameterized as `BTB_BITS`. A 64-entry default with a compatible PC hash improved both benchmarks; the 32-entry mapping remains available with `-GBTB_BITS=5` for an area comparison.

## RV32I 45 nm pre-layout estimates

The table below is retained as a **pre-fix, input-only proxy** so earlier
published numbers remain reproducible. It is not a valid gated-versus-ungated
power comparison: the old script propagated only 96 top-level inputs and did
not annotate the internally generated `GCK` nets.

| Default cache system | Highest passing MHz | Cell area, mm² | Dhrystone mW/GHz | Minesweeper mW/GHz |
|---|---:|---:|---:|---:|
| Ungated | 287 | 0.10353 | 228.39 | 234.14 |
| Gated | 302 | 0.09614 | 292.81 | 340.99 |

Yosys and ABC mapped the CPU and both flip-flop caches. OpenSTA used Nangate45 typical at 1.1 V and 25 °C, 200 ps I/O delays, 50 ps transitions, 100 ps setup uncertainty and 5 fF loads. The gated design passed at 302 MHz with 0.455 ps setup margin and missed at 303 MHz. The previous core met 274 MHz. The 32 reported unconstrained data endpoints are constant-zero x0 inputs, checked by [check_sta.py](check_sta.py).

The current flow maps one gated netlist and uses workload traces for both clock scenarios. Run #21 replaced the legacy power comparison with the estimates in the tracker above. The full-clock case forces clock activity for the power model. It retains the gate cells and the original functional trace. Routing, clock-tree synthesis, SRAM macros and backing RAM are excluded.

## Design inspiration

Gerard Williams's Qualcomm Oryon talk at [Hot Chips 2024](https://www.hc2024.hotchips.org/) motivated the distributed scheduling and rename/retire organization. See the [session recording](https://www.youtube.com/watch?v=uC0Jpfy5uj8) and [technical coverage](https://chipsandcheese.com/p/hot-chips-2024-qualcomms-oryon-core). The five-wide front end, 32 ROB slots, age-ordered integer select, separate LSU queue, recovery logic and clock-gating hooks are independent choices for this educational RISC-V implementation.
