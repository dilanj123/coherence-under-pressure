# Toolchain: OSS CAD Suite (yosys/verilator/cocotb) + a Python venv.
# Override if yours live elsewhere: make OSS=/path/bin VENV=/path/venv
OSS  ?= $(HOME)/workspace/tools/oss-cad-suite/bin
VENV ?= $(HOME)/workspace/tools/venv
export PATH := $(VENV)/bin:$(OSS):$(PATH)

.PHONY: all oracle sim lint synth clean
all: oracle sim synth

oracle:
	$(VENV)/bin/python -m unittest discover -s model -v

sim:
	$(MAKE) -C tb

lint:
	$(OSS)/verilator --lint-only --language 1800-2012 -Wall \
	    rtl/private_cache.sv rtl/coherence_top.sv --top-module coherence_top

synth:
	mkdir -p results
	$(OSS)/yosys -q -l results/synth_ecp5.log synth.ys
	@grep -E 'LUT4|TRELLIS_FF' results/synth_ecp5.log | tail -2

clean:
	$(MAKE) -C tb clean
	rm -rf tb/sim_build tb/__pycache__ model/__pycache__
