TOPLEVEL_LANG := verilog
SIM ?= verilator
TOPLEVEL := coherence_top
COCOTB_TEST_MODULES := test_coherence
VERILOG_SOURCES := $(abspath ../rtl/private_cache.sv) $(abspath ../rtl/coherence_top.sv)
COMPILE_ARGS += --language 1800-2012
include $(shell cocotb-config --makefiles)/Makefile.sim
