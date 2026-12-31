ZIG = python3 -m ziglang
VERILATOR ?= verilator-cli
EXT = -DRV32G
CORE_SRCS = core.sv cache.sv integer.sv g_unit.sv rv_fp.sv

.PHONY: all test play clean dhrystone dhrystone-i rv32i
all: obj_dir/Vcore game.bin

obj_dir/Vcore: $(CORE_SRCS) sim.cpp
	$(VERILATOR) $(EXT) $(PARAMS) --cc --exe --build --assert -j 4 --top-module core $(CORE_SRCS) sim.cpp

game.bin: game.c link.ld start.S
	$(ZIG) cc -target riscv32-freestanding -mcpu=generic_rv32 -O2 -nostdlib -Tlink.ld start.S game.c -o game.elf
	$(ZIG) objcopy -O binary game.elf game.bin

test: all
	python3 test.py

play: all
	./obj_dir/Vcore

dhrystone: obj_dir/Vcore
	SIM=./obj_dir/Vcore python3 dhrystone.py --rv32g
	SIM=./obj_dir/Vcore python3 verify.py build45/dhry-g/dhry.bin

dhrystone-i: rv32i
	SIM=./build45/rv32i/Vcore python3 dhrystone.py
	SIM=./build45/rv32i/Vcore python3 verify.py build45/dhry/dhry.bin

rv32i: build45/rv32i/Vcore

build45/rv32i/Vcore: core.sv cache.sv integer.sv sim.cpp
	mkdir -p build45
	$(VERILATOR) --cc --exe --build --assert -j 4 --Mdir build45/rv32i --top-module core core.sv cache.sv integer.sv sim.cpp

clean:
	rm -rf obj_dir build45 game.bin game.elf

.PHONY: ppa45
ppa45: all dhrystone
	bash run45.sh

.PHONY: waveform gated-test
waveform:
	mkdir -p build45
	$(VERILATOR) $(EXT) --cc --exe --build --assert --trace-vcd --timescale 1ns/1ps -j 4 --Mdir build45/wave --top-module core $(CORE_SRCS) $(CURDIR)/sim.cpp
	python3 waveform.py

# synth45.ys emits gated.v just after ICG insertion, before cell mapping.
gated-test: obj_dir/Vcore
	$(VERILATOR) --cc --exe --build -Wno-UNOPTFLAT --trace-vcd --trace-structs --Mdir build45/gate -j 4 --top-module core build45/gated.v icg_model.sv $(CURDIR)/sim.cpp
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

.PHONY: rv32g test-g
rv32g: build45/rv32g/Vcore

build45/rv32g/Vcore: $(CORE_SRCS) sim.cpp
	mkdir -p build45
	$(VERILATOR) -DRV32G --cc --exe --build --assert -j 4 --Mdir build45/rv32g --top-module core $(CORE_SRCS) $(CURDIR)/sim.cpp

test-g: demo-g game.bin
	python3 test_g.py
	SIM=build45/rv32g/Vcore python3 -c "from verify import compare,WIN; print('G build Minesweeper matched',compare('game.bin',WIN),'retirements')"

.PHONY: demo-g check-g
demo-g: build45/rv32g/Vcore
	$(ZIG) cc -target riscv32-freestanding -mcpu=generic_rv32+m+a+f+d+zicsr+zifencei -mabi=ilp32d -nostdlib -Tlink.ld example_g.S -o build45/rv32g/demo.elf
	$(ZIG) objcopy -O binary build45/rv32g/demo.elf build45/rv32g/demo.bin
	TRACE=1 build45/rv32g/Vcore '' build45/rv32g/demo.bin

check-g:
	yosys -p 'read_verilog -sv -DRV32G core.sv cache.sv integer.sv rv_fp.sv g_unit.sv; hierarchy -check -top core; proc; check -assert'

.PHONY: dhrystone-g
dhrystone-g: rv32g
	python3 dhrystone.py --rv32g
	SIM=build45/rv32g/Vcore python3 verify.py build45/dhry-g/dhry.bin
