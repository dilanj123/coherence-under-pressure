# Core-timing constraint for the OOC shell (see README.md).
# Single clock, 50 MHz target; the Makefile --freq mirrors this.
# No IO delays: there is no board, and the shell registers every
# core input/output, so the paths measured are FF <-> core.
# Achieved Fmax is whatever the routed report says.
create_clock -name clk -period 20.000 [get_ports clk]
