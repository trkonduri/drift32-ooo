# Drift32-OOO

A 32-bit RISC-V processor in SystemVerilog with RV32I and optional RV32G builds that can dispatch and retire two instructions per cycle. It runs the same bare-metal Minefield and Dhrystone programs as [Drift32](https://github.com/trkonduri/drift32).

[C to assembly, objects and binary](BUILD.md) · [CPU VCD](cache.vcd) · [Clock gate VCD](clock.vcd) · [Reports](results.txt)

![Parametric RV32I core with registered memory path](architecture.svg)

## RV32G build

Run **`make test`** for the default RV32G simulator. Run `make test-g` for the extension regression suite and `make dhrystone` for the RV32G benchmark. Use `make rv32i` and `make dhrystone-i` for the smaller RV32I comparison build. [RV32G design and results](RV32G.md) covers the serialized execution path, atomics, floating-point behavior, verification scope and limitations. The schematic, waveforms and 45 nm estimates below describe the base RV32I build.

## Configuration

The default is a dual-dispatch RV32G CPU. Parameter widths are in bits. Increase a width by one to double that structure. Integer registers remain 32-bit. The G build adds the serialized multiply, atomic, CSR and floating-point execution path.

| Parameter | Default | Meaning |
|---|---:|---|
| ROB_BITS | 3 | 4, 8 or 16 ROB entries for widths 2, 3 or 4 |
| BHT_BITS | 7 | 128 branch counters, supported widths 2 through 10 |
| LEVELS | 2 | 0 for delayed RAM, 1 for L1 only, 2 for L1 and L2 |
| L1_BITS | 4 | 16 direct-mapped words, 64 bytes |
| L2_BITS | 6 | 64 direct-mapped words, 256 bytes |
| MEM_CYCLES | 1 | Positive refill delay after a last-level miss |

Use 1 ≤ L1_BITS < L2_BITS ≤ 13. The small default data caches keep flip-flop synthesis tractable. Fetch still uses separate ideal instruction ports. Rebuild explicitly after changing parameters. The benchmark and waveform targets assume the defaults, so rebuild those before running them.

```sh
make -B obj_dir/Vcore PARAMS="-GROB_BITS=4 -GBHT_BITS=8 -GL1_BITS=5 -GL2_BITS=7"
make -B obj_dir/Vcore
```

## Memory path

The previous critical path ran from the ROB head through memory selection to mem_read. A FIFO now tracks memory tags at dispatch. Its first tag identifies the oldest unissued operation. The cache registers the address before lookup. At 270 MHz mem_read has 2.002 ns of slack, up from 0.065 ns. The new worst path runs from a source tag to a ROB fault bit. The current default simulator includes the RV32G unit, while the published 45 nm estimates remain for the RV32I build.

[cache.sv](cache.sv) implements a blocking, single-outstanding data hierarchy. An L1 hit responds one cycle after issue, an L2 hit after two and a cold miss after three with the default one-cycle refill. Independent integer instructions can still execute. Full-word stores write through and allocate both levels. Partial stores invalidate matching words and update RAM using byte enables. Console accesses bypass both levels. Wrong-path requests are cancelled on redirect. Speculative refills that completed before a redirect can remain cached.

## Read the simulation

![37 cycles from the conflict test](waveform.svg)

Open [cache.vcd](cache.vcd) in GTKWave for all RTL signals. The chart samples the settled inputs before each rising edge after reset. The 1 ns simulation period is illustrative. Orange marks misses and stores, green marks hits. A miss pulse starts a refill. RAM read pulses appear only when external data is consumed in this test.

| Cycle | Observed behavior |
|---|---|
| 2–4 | Load address 128. An independent ADDI issues in C3. Both caches miss by C4. |
| 10–12 | RAM supplies 5. The dependent ADDI uses it in C11 to compute 12. A second load hits L1 in C12. |
| 13–21 | Address 192 returns 9. It shares L1 index 0 with 128, but their L2 indices are 48 and 32. |
| 22–24 | Address 128 misses L1 and hits L2 in C24. There is no RAM read. |
| 26 | A byte store writes 42 to address 129 with mask 0010. Both copies of the word are invalidated. |
| 35–37 | RAM returns 0x00002A05. The final load retires in C37. The low byte still holds 5. |

The test retires eight instructions in 37 cycles. Its deliberately conflicting addresses stress the cache. [waveform.py](waveform.py) checks all register results and the hit counts.

## Clock gating

Yosys inserts 177 latch-based Nangate CLKGATE_X8 cells for groups of at least eight shared-enable flops, covering 6,827 of 7,420 flops. The RTL uses synchronous enables. The simulation model in [icg_model.sv](icg_model.sv) captures enable only while CK is low. In [clock.vcd](clock.vcd), CK rises at 5, 15, 25 and 35 ns. Only 15 and 35 ns reach GCK. Enabling at 7 ns creates no extra edge and disabling at 17 ns preserves the active pulse. This is a unit test. The separate post-insertion functional test compares the full CPU with RTL before standard-cell mapping, without gate delays.

### How the core works

- Fetch reads two 32-bit words. Direct jumps use their encoded targets. Conditional branches use 128 two-bit counters. A 32-entry table indexes indirect targets by XORing two five-bit PC slices. Tags and targets hold word addresses in the 64 KiB memory. A four-entry return stack tracks x1 calls and canonical returns at fetch. A redirect clears the stack. Predictions are checked against full addresses at retirement.
- Rename maps each destination to an eight-entry circular reorder buffer (ROB) slot. The second instruction sees the first instruction's new mapping. Retiring slots can be allocated again on the same edge after old source tags are released. Register x0 always reads zero.
- Each of two integer banks selects its oldest ready instruction. A third scheduler handles the oldest memory operation. Up to three operations can issue when the queues have a backlog.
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
make play
make dhrystone
make variants
make ppa45
make gated-test
```

The Dhrystone, variants and PPA targets need network access for hash-checked inputs. The 45 nm flow also needs curl, sha256sum, Yosys 0.52 with ABC and OpenSTA 2.0.17 as sta. Run make clean to remove generated outputs.

The tests cover six game replays, dependencies within a dispatch pair, ROB wraparound, wrong-path stores and input, precise faults and 24,000 generated instructions across 12 seeds. [The reference interpreter](verify.py) checks retired PCs, register results and memory effects. It matched 256,199 game retirements and 791,972 Dhrystone retirements including setup and validation.

## RV32I measured IPC

Each run uses the same program binaries. Dhrystone counts 790,571 retirements within 1,000 loop iterations. The Minefield win retires 256,199 instructions. All five configurations matched 791,972 Dhrystone retirements including setup and validation. [variants.sh](variants.sh) specifies every override.

| Memory configuration | Minefield IPC | Dhrystone IPC |
|---|---:|---:|
| Delayed RAM only | 1.354 | 0.518 |
| 64 B L1 | 1.561 | 0.910 |
| 64 B L1 and 256 B L2 | 1.573 | 1.004 |
| Small, 4 ROB entries and 3 refill cycles | 1.319 | 0.853 |
| Large, 16 ROB entries, 128 B L1 and 512 B L2 | 1.617 | 1.019 |

Adding L2 to L1 raised IPC by 10.3% on Dhrystone and 0.7% on Minefield. The default hierarchy recorded 19,991 Dhrystone L2 hits and 21,013 last-level misses, including speculative accesses. The previous ideal-memory model reached 1.519 Dhrystone IPC and 1.615 Minefield IPC. The blocking memory port and realistic delay assumption cost cycles compared with that baseline.

## PPA and IPC iteration

The checked-in default uses a one-cycle last-level refill. This is a deliberate low-latency cache-model parameter, not an off-chip DRAM claim. The same RV32G binaries were run before and after the change, with all retirement checks enabled.

| Candidate | Minefield IPC | Dhrystone IPC | Dhrystone cycles | Area, mm² | Highest passing Fmax | Decision |
|---|---:|---:|---:|---:|---:|---|
| Baseline, six-cycle refill | 1.57279 | 0.96520 | 781,620 | 0.09563 | 274 MHz* | Reference only |
| Tuned, one-cycle refill | **1.57433** | **1.14958** | **656,260** | 0.09545 | 302 MHz | Cache-only baseline |
| Tuned plus independent-load bypass | 1.57444 | **1.21055** | **623,209** | **0.09551** | **270 MHz** | **Checked in** |
| Larger L1/L2 sweep (best raw IPC) | 1.57649 | 1.26759 | 595,164 | ~0.13512 | Not characterized | Rejected: +41.6% area; IPC/mm² was ~26% worse |
| 16-entry ROB sweep | 1.61604 | 1.15309 | — | Not characterized | Not characterized | Rejected: Minefield-only gain; Dhrystone regressed and timing/area worsened |
| Wider BHT (8/9 bits) | No measurable gain | No measurable gain | — | Not characterized | Not characterized | Rejected: extra predictor state without IPC benefit |

Minefield retires 256,199 instructions in every run. Dhrystone retires 754,423 instructions and the independent checker matches every retirement. The final setting reduces Dhrystone cycles by 20.3% and raises its IPC by 25.4% versus the six-cycle baseline.

The final RV32I Nangate45 proxy maps 58,958 cells and 0.09551 mm², versus 59,403 cells and 0.09545 mm² for the one-cycle cache-only baseline. Area changes by +0.07%. OpenSTA passes at 270 MHz for the final setting versus 302 MHz for the earlier cache-only mapping. Even at those highest passing frequencies, instruction throughput improves by 12.1% and the Dhrystone IPC/area score improves by 25.3%. The rejected rows were screened on the measured raw IPC first, then on area and timing: larger caches and ROB capacity did more work but consumed the PPA budget, while wider BHTs did not move IPC. “Not characterized” means the option was rejected before a dedicated final OpenSTA sweep, not that it was assumed to meet timing. The asterisked six-cycle Fmax is carried from the earlier mapping; the final candidate and one-cycle baseline use the same current proxy flow. The published G build remains functionally checked in simulation. The G extension netlist is larger and is kept outside this small-cache synthesis proxy so the educational flow stays tractable.

The load bypass follows the split issue and load/store dependency ideas described in the [BOOM issue-unit documentation](https://docs.boom-core.org/en/latest/sections/issue-units.html) and [BOOM LSU documentation](https://docs.boom-core.org/en/latest/sections/load-store-unit.html). Independent younger RAM loads can pass a held store; same-word accesses, partial stores and MMIO remain ordered. Wider BHT tables and larger cache configurations were also measured. They improved raw IPC less efficiently after area and timing were included, so the smaller hierarchy with conservative bypass is the checked-in point.

## RV32I 45 nm pre-layout estimates

| Default cache system | Highest passing MHz | Cell area, mm² | Dhrystone mW/GHz | Minefield mW/GHz |
|---|---:|---:|---:|---:|
| Ungated | 287 | 0.10353 | 228.39 | 234.14 |
| Gated | 302 | 0.09614 | 292.81 | 340.99 |

Yosys and ABC mapped the CPU and both flip-flop caches. OpenSTA used Nangate45 typical at 1.1 V and 25 °C, 200 ps I/O delays, 50 ps transitions, 100 ps setup uncertainty and 5 fF loads. The gated design passed at 302 MHz with 0.455 ps setup margin and missed at 303 MHz. The previous core met 274 MHz. The 32 reported unconstrained data endpoints are constant-zero x0 inputs, checked by [check_sta.py](check_sta.py).

At 270 MHz the gated estimate was 79.06 mW for Dhrystone and 92.07 mW for Minefield. Divide by 0.270 GHz for the normalized figures. The gated estimates exceed the ungated estimates. OpenSTA propagated simulated input activity on 96 bits without internal gated-clock waveforms. This comparison does not establish a power saving. Routing, clock-tree synthesis, SRAM macros and backing RAM are excluded. Treat the clock limit as a model result with little margin. To compare ungated mapping, omit the clockgate line in synth45.ys and sweep 270, 287 and 288 MHz in run45.sh in a separate copy.

## Design inspiration

Gerard Williams's Qualcomm Oryon talk at [Hot Chips 2024](https://www.hc2024.hotchips.org/) motivated the distributed scheduling and rename/retire organization. See the [session recording](https://www.youtube.com/watch?v=uC0Jpfy5uj8) and [technical coverage](https://chipsandcheese.com/p/hot-chips-2024-qualcomms-oryon-core). The two-wide front end, eight ROB slots, parity banks and recovery logic are independent choices for this educational RISC-V implementation.
