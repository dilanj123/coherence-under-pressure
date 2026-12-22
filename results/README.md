# Results

Measured locally 22 Dec 2026 (OSS CAD Suite: Yosys 0.71, Verilator 5.055,
cocotb 2.1.0). Reproduce with `make oracle sim lint synth`.

- Oracle self-tests: 7/7 pass.
- Cocotb: 5/5 pass (directed MESI walk, conflict eviction, simultaneous
  requests + backpressure, 600+300 seeded random ops vs oracle with all
  counters compared, negative control).
- Verilator lint `-Wall`: clean.
- Yosys `synth_ecp5`: 4,426 LUT4 / 3,259 FF, unrouted, no timing claim.
  Async-read arrays map to registers/LUTs, not BRAM. Full log:
  `results/synth_ecp5.log` after `make synth` (not committed).
