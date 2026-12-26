ZIG = python3 -m ziglang
VERILATOR ?= verilator-cli
.PHONY: all test play clean dhrystone
all: obj_dir/Vcore game.bin

obj_dir/Vcore: core.sv cache.sv integer.sv sim.cpp
	$(VERILATOR) $(PARAMS) --cc --exe --build --assert -j 4 --top-module core core.sv cache.sv integer.sv sim.cpp

game.bin: game.c link.ld start.S
	$(ZIG) cc -target riscv32-freestanding -mcpu=generic_rv32 -O2 -nostdlib -Tlink.ld start.S game.c -o game.elf
	$(ZIG) objcopy -O binary game.elf game.bin

test: all
	python3 test.py

play: all
	./obj_dir/Vcore

dhrystone: obj_dir/Vcore
	python3 dhrystone.py
	python3 verify.py build45/dhry/dhry.bin

clean:
	rm -rf obj_dir build45 game.bin game.elf

.PHONY: ppa45
ppa45: all dhrystone
	bash run45.sh

.PHONY: waveform gated-test
waveform:
	mkdir -p build45
	$(VERILATOR) --cc --exe --build --assert --trace-vcd --timescale 1ns/1ps -j 4 --Mdir build45/wave --top-module core core.sv cache.sv integer.sv $(CURDIR)/sim.cpp
	python3 waveform.py

# synth45.ys emits gated.v just after ICG insertion, before cell mapping.
gated-test: obj_dir/Vcore
	$(VERILATOR) --cc --exe --build -Wno-UNOPTFLAT --Mdir build45/gate -j 4 --top-module core build45/gated.v icg_model.sv $(CURDIR)/sim.cpp
	python3 gate_check.py

.PHONY: clock-wave variants
clock-wave:
	mkdir -p build45
	$(VERILATOR) --binary --timing --trace-vcd --assert --top-module gate_tb -j 3 --Mdir build45/icg --timescale 1ns/1ps gate_tb.sv icg_model.sv
	build45/icg/Vgate_tb

variants: dhrystone
	bash variants.sh

.PHONY: example
example: obj_dir/Vcore
	bash example.sh
