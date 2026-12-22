# Results

Measured locally 22 Dec 2026 (OSS CAD Suite: Yosys 0.71, Verilator 5.055,
cocotb 2.1.0, nextpnr-ecp5, SymbiYosys/bitwuzla). Reproduce with
`make oracle sim lint synth route formal`.

- Oracle self-tests: 7/7 pass.
- Cocotb: 5/5 pass (directed MESI walk, conflict eviction, simultaneous
  requests + backpressure, 600+300 seeded random ops vs oracle with all
  counters compared, negative control).
- Verilator lint `-Wall`: clean.
- Yosys `synth_ecp5`: 4,426 LUT4 / 3,259 FF (bare top). Async-read
  arrays map to registers/LUTs, not BRAM. Full log:
  `results/synth_ecp5.log` after `make synth` (not committed).
- ECP5 route (`flow/ecp5/`, OOC shell, LFE5U-25F/CABGA381/speed-6,
  seed 1, 50 MHz constraint): 68.50 MHz achieved, slack +5.40 ns,
  worst path 14.60 ns routing-dominated; 6,142/24,288 COMB (25%),
  3,596 FF (15%) incl. shell. Core timing only, no board/IO claim.
- Scoped formal (`make formal`, SymbiYosys/bitwuzla): all-properties
  BMC depth 12 pass, state-only BMC depth 24 pass, cover depth 20
  pass (M/E/S-S/stored-load reached). Bounded, not an unbounded proof.
