# ECP5 route flow (core timing)

Place-and-route of `coherence_top` on ECP5 for an honest core Fmax.
No board, pinout, or IO timing claim is made by this flow; the
number is whatever the routed report says.

## Run

```sh
make -C flow/ecp5 route OSS_CAD_BIN=$HOME/workspace/tools/oss-cad-suite/bin/
```

(Omit `OSS_CAD_BIN` if `yosys`/`nextpnr-ecp5` are on `PATH`; note the
trailing slash.) Outputs land in `flow/ecp5/build/` (gitignored):
`yosys.log`, `nextpnr.log`, `report.json`, `coherence_ooc.cfg`, plus
a printed summary (utilisation, achieved Fmax vs constraint, slack,
critical-path endpoints). `make clean` removes them. From the repo
root, `make route` does the same with the root Makefile's paths.

## Why an out-of-context shell

`coherence_top` exposes 369 IO bits (84 in / 285 out; the 13 event
counters are 208 of the outputs) and there is no board or pinout, so
routing the bare top would measure pin placement, not the core.
`coherence_ooc.sv` is the standard OOC substitute:

- each core input bit (except `clk`/`rst_n`) is driven by its own
  shift-register FF fed from a `serial_in` pin — input paths are
  FF → core;
- each core output bit is captured in its own FF every cycle —
  output paths are core → FF;
- captured outputs are XOR-reduced through a register to one
  `xor_out` pin so nothing is trimmed (the XOR tree is a separate
  FF → FF path).

Consequences, stated plainly: this measures **core** timing with
registered IO. It says nothing about real pin/board timing, IO
standards, or input/output delays, and the shell adds 370 FF
(84 shift + 285 capture + 1 XOR) plus the XOR tree to the resource
count. It is not a functional top.

## Constraints and device

- `timing.sdc`: single clock, 20 ns (50 MHz) target; `--freq 50` in
  the Makefile mirrors it (keep the two in sync). No IO delays.
- No LPF: only `clk`/`rst_n`/`serial_in`/`xor_out` reach pins and
  there is no board to constrain them to, so nextpnr auto-places
  them (`--lpf-allow-unconstrained`).
- Device LFE5U-25F (`--25k` — the bare top is 4,426 LUT4 unrouted,
  so it fits the small part), package CABGA381, speed grade 6
  (slowest, i.e. conservative).
- `--timing-allow-fail`: the route completes and reports achieved
  Fmax even if 50 MHz is missed. Seed 1, default router; no seed
  farming.

## Reading the result

nextpnr does not emit WNS/TNS directly; `summary.py` derives slack
from achieved Fmax vs the constraint period and pulls the worst
critical-path endpoints from `report.json`. Hold is not separately
reported by nextpnr-ecp5; the `<async>` paths in `nextpnr.log` are
the unconstrained shell pins (`rst_n`/`serial_in` in, `xor_out` out).

## Measured result (2026-12-22, seed 1, default router)

Routed on LFE5U-25F/CABGA381/speed-6 at a 50 MHz constraint:
**achieved Fmax 68.50 MHz — 50 MHz met** (slack +5.40 ns;
pre-route placement estimate 52.11 MHz). Utilisation incl. shell:
TRELLIS_COMB 6,142/24,288 (25%), TRELLIS_FF 3,596 (15%), DP16KD 0,
IO 4. Yosys synth of the shell top: 5,882 LUT4 + 1,410 PFUMX +
531 L6MUX21 + 104 CCU2C, 3,596 FF (shell adds 370 FF + XOR tree
over the bare top's 4,426 LUT4 / 3,259 FF unrouted). No BRAM: the
async-read cache/directory/memory arrays map to registers and LUT
muxing, as in the bare-top synth.

Worst path 14.60 ns, routing-dominated (2.41 ns logic / 12.19 ns
routing): shell input FF through `resp0_ready`-derived control/mux
logic into the `out_capture[95]` capture-FF input mux (the
`cnt_writeback` MSB bit; cell names are synth-mangled, so read
this as "control into a counter-capture mux", not a datapath
limit). The +5.40 ns headline slack is 20.00 − 14.60 ns from
that critical path. Async shell-pin paths:
7.64 ns in (`rst_n`), 1.66 ns out (`xor_out`), unconstrained.

At 68.50 MHz a transaction occupies the directory for 3–9 cycles
depending on path (hit 3; miss with intervention 7; victim
writeback plus invalidate 9), i.e. roughly 8–23M ops/s serialized
— a ceiling derived from the routed clock and FSM length, not
measured sustained throughput, and not a board claim.
