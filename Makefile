# Toolchain: OSS CAD Suite (yosys/verilator/cocotb) + a Python venv.
# Override if yours live elsewhere: make OSS=/path/bin VENV=/path/venv
OSS  ?= $(HOME)/workspace/tools/oss-cad-suite/bin
VENV ?= $(HOME)/workspace/tools/venv
export PATH := $(VENV)/bin:$(OSS):$(PATH)

.PHONY: all oracle sim lint synth route formal clean
all: oracle sim synth

oracle:
	$(VENV)/bin/python -m unittest discover -s model -v

sim:
	$(MAKE) -C tb

lint:
	$(OSS)/verilator --lint-only --language 1800-2012 -Wall \
	    rtl/coherence_pkg.sv rtl/private_cache.sv rtl/backing_sram.sv rtl/coherence_counters.sv rtl/directory.sv rtl/coherence_top.sv --top-module coherence_top

synth:
	mkdir -p results
	$(OSS)/yosys -q -l results/synth_ecp5.log synth.ys
	@grep -E 'LUT4|TRELLIS_FF' results/synth_ecp5.log | tail -2

# ECP5 place-and-route, core timing via the OOC shell (flow/ecp5/).
route:
	$(MAKE) -C flow/ecp5 route OSS_CAD_BIN=$(OSS)/

# Scoped formal: all-properties BMC depth 12, state-only BMC
# depth 24, cover depth 20 (formal/coherence.sby).
formal:
	$(OSS)/sby -f -d formal/build_bmc formal/coherence.sby bmc
	$(OSS)/sby -f -d formal/build_state formal/coherence.sby state
	$(OSS)/sby -f -d formal/build_cover formal/coherence.sby cover

clean:
	$(MAKE) -C tb clean
	$(MAKE) -C flow/ecp5 clean
	rm -rf tb/sim_build tb/__pycache__ model/__pycache__ \
	    formal/build_bmc formal/build_state formal/build_cover
