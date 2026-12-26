ZIG = python3 -m ziglang
VERILATOR ?= verilator-cli
.PHONY: all test play clean dhrystone
all: obj_dir/Vcore game.bin

obj_dir/Vcore: core.sv integer.sv sim.cpp
	$(VERILATOR) --cc --exe --build --assert -j 4 --top-module core core.sv integer.sv sim.cpp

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
