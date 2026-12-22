# ECP5 place-and-route of coherence_top, core timing.
#
#   make -C flow/ecp5 route OSS_CAD_BIN=$HOME/workspace/tools/oss-cad-suite/bin/
#
# (Omit OSS_CAD_BIN if yosys/nextpnr-ecp5 are on PATH.)
#
# Routed top is the OOC shell coherence_ooc (registered IO, see
# README.md): the bare top has 369 IO bits and no board/pinout, so
# only clk/rst_n/serial_in/xor_out reach pins, auto-placed
# (--lpf-allow-unconstrained, no LPF). This measures core Fmax,
# not board IO timing.
#
# Device LFE5U-25F (--25k; the design is ~4.4k LUT4 unrouted, so it
# fits the small part with room), CABGA381, speed grade 6 (slowest).
# Target 50 MHz (timing.sdc + --freq, kept in sync manually);
# --timing-allow-fail so the route completes and reports achieved
# Fmax honestly instead of aborting. Seed 1 only, no seed farming.
OSS_CAD_BIN ?=
YOSYS       ?= $(OSS_CAD_BIN)yosys
NEXTPNR     ?= $(OSS_CAD_BIN)nextpnr-ecp5
PYTHON      ?= python3
FREQ        ?= 50
SEED        ?= 1
SPEED       ?= 6
DEVICE      ?= --25k
PACKAGE     ?= CABGA381

ROOT  := ../..
BUILD := build
RTL   := $(ROOT)/rtl/coherence_pkg.sv $(ROOT)/rtl/private_cache.sv $(ROOT)/rtl/backing_sram.sv $(ROOT)/rtl/coherence_counters.sv $(ROOT)/rtl/directory.sv $(ROOT)/rtl/coherence_top.sv \
         coherence_ooc.sv

.PHONY: route synth summary clean
route: $(BUILD)/nextpnr.log summary

synth: $(BUILD)/coherence_ooc.json

$(BUILD)/coherence_ooc.json: $(RTL) Makefile
	mkdir -p $(BUILD)
	$(YOSYS) -Q -l $(BUILD)/yosys.log -p \
	  "read_verilog -sv $(RTL); synth_ecp5 -top coherence_ooc -json $@; stat"

$(BUILD)/nextpnr.log: $(BUILD)/coherence_ooc.json timing.sdc Makefile
	$(NEXTPNR) $(DEVICE) --package $(PACKAGE) --speed $(SPEED) \
	  --json $(BUILD)/coherence_ooc.json \
	  --freq $(FREQ) --sdc timing.sdc \
	  --lpf-allow-unconstrained --seed $(SEED) \
	  --timing-allow-fail \
	  --report $(BUILD)/report.json \
	  --textcfg $(BUILD)/coherence_ooc.cfg \
	  -l $(BUILD)/nextpnr.log

summary:
	@$(PYTHON) summary.py $(BUILD)/report.json $(BUILD)/nextpnr.log

clean:
	rm -rf $(BUILD)
