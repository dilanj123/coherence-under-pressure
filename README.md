# Coherence Under Pressure

A small directory-based MESI coherence system in SystemVerilog: two agents,
two private write-back caches, one directory, backing SRAM. Built to show
the protocol working end to end — GetS/GetM, invalidate/ack, dirty
intervention, writeback, silent E→M — with a Python oracle checking every
operation. MSI was the first milestone; the Exclusive state is included, so
this is the full MESI version.

It is **not** a CPU, a NoC, or CHI. There are no outstanding transactions
to reorder: the directory runs one transaction at a time.

```mermaid
flowchart LR
    A0["Agent 0"] -->|load/store/evict| C0["Cache 0<br/>4 sets × 2 ways"]
    A1["Agent 1"] -->|load/store/evict| C1["Cache 1<br/>4 sets × 2 ways"]
    C0 <-->|GetS/GetM/Upgrade<br/>Inv/Ack, Fwd/Data| D["Directory<br/>state + sharers"]
    C1 <-->|GetS/GetM/Upgrade<br/>Inv/Ack, Fwd/Data| D
    D <--> M["Backing SRAM<br/>64 lines × 32 bit"]
```

## Spec

- **Geometry.** Line addresses are 6 bits (64 lines). Index = `addr[1:0]`,
  tag = `addr[5:2]`. Each cache is 4 sets × 2 ways, write-back, LRU
  replacement (empty way first). A line holds one 32-bit word.
- **Interface.** Per agent: `req_valid/ready`, `req_op` (0 load, 1 store,
  2 evict), `req_addr`, `req_wdata`; `resp_valid/ready`, `resp_data`,
  `resp_hit`. Response data is the loaded word, the stored word, or the
  evicted word (0 if the line was absent). Single clock, active-low reset.
  Memory resets to `0xA500_0000 | addr` so lines are easy to tell apart.
- **Ordering model.** Serialized: the directory accepts one request at a
  time (round-robin if both agents ask together) and finishes it —
  including any invalidate/ack or intervention — before accepting the
  next. The other agent just sees `req_ready` low. So per-line order is
  exactly acceptance order, and a load always returns the most recent
  store in that order. `resp_valid`/data hold stable until `resp_ready`.
- **Protocol.** Load miss = GetS: granted **E** if no other copy exists,
  else **S**; against an E/M owner the directory forwards the request,
  the owner downgrades to S, and dirty M data is written back to memory
  (intervention) before the grant. Store miss = GetM: any peer copy is
  invalidated (Inv/Ack; dirty data written back) and the line is filled
  **M**. Store hit in S = Upgrade (invalidate peer if present, then M).
  Store hit in E goes silently to M — no message. Store/load hit in M/S
  needs no message. A miss first evicts its victim way if occupied
  (dirty: writeback; clean: directory drops the sharer), then fills.
  Explicit evict does the same for a named line and is a no-op if absent.
- **Invariants** (checked by the oracle): at most one M or E copy, and it
  is the only copy; S copies all agree; clean copies match memory; the
  directory's state/sharers exactly match the caches.
- **Observability.** `msg_valid/code/sender` traces one transport message
  per cycle (GetS, GetM, Upgrade, Inv, InvAck, Fwd, Data, Writeback,
  CleanEvict, Grant), and `cnt_*` counters total each event. Both match
  the oracle's counts, which is how the tests prove the paths were taken.

## Layout

| Path | What |
|---|---|
| `rtl/private_cache.sv` | One 4×2 cache: lookup, victim choice, fill/update/invalidate commands |
| `rtl/coherence_top.sv` | Directory FSM, transport messages, backing SRAM, counters |
| `model/coherence_oracle.py` | The same MESI rules in Python, plus invariant checks |
| `model/test_oracle.py` | Oracle self-tests |
| `tb/test_coherence.py` | Cocotb: directed walk, conflicts, arbitration/backpressure, seeded random vs oracle, negative control |
| `flow/ecp5/` | ECP5 place-and-route via a registered-IO OOC shell (`timing.sdc`, Makefile, measured result) |
| `formal/coherence.sby` | Scoped formal (SymbiYosys): BMC + cover; properties in `coherence_top.sv` under `ifdef FORMAL` |

## Run it

Needs OSS CAD Suite (Verilator/Yosys/cocotb) and a Python venv; override
`OSS=`/`VENV=` if yours are elsewhere (defaults are the author's paths).

```bash
make oracle   # Python oracle self-tests
make sim      # cocotb RTL tests (Verilator)
make lint     # Verilator -Wall
make synth    # Yosys synth_ecp5 -> results/synth_ecp5.log
make route    # ECP5 place-and-route, core Fmax (flow/ecp5/)
make formal   # scoped formal: BMC + cover (formal/coherence.sby)
```

## Results (measured locally, 22 Dec 2026)

- Oracle self-tests: **7/7 pass**, including 2,000 random ops with
  invariant checks.
- Cocotb: **5/5 pass** — directed MESI walk (every message kind seen),
  conflict evictions, simultaneous requests + response backpressure,
  seeded random vs oracle (3,000 ops over 16 lines + 2,000 over 64, every
  response and all 13 counters compared), and a negative control proving
  the checker rejects corrupted data/hit/counters.
- Verilator lint `-Wall`: clean.
- Yosys `synth_ecp5`: **4,426 LUT4 / 3,259 FF** for the bare top. The
  async-read cache/directory/memory arrays map to registers and LUT
  muxing, not BRAM — fine at this size, and the first thing to change
  if it grew.
- ECP5 place-and-route (`flow/ecp5/`, OOC registered-IO shell,
  LFE5U-25F/CABGA381/speed-6, seed 1): **68.50 MHz achieved vs
  50 MHz constraint** (slack +5.40 ns, worst path 14.60 ns,
  routing-dominated). Utilisation incl. shell: 6,142/24,288 COMB
  (25%), 3,596 FF (15%), no BRAM. Core timing only — no board/IO
  claim.
- Scoped formal (`formal/coherence.sby`, SymbiYosys/bitwuzla, one
  symbolic line under arbitrary traffic to any address; only
  assumption `req_op != 3`): **all-properties BMC depth 12 pass**
  (SWMR, clean copies match memory, directory matches caches at
  quiescent points, load returns latest store vs a shadow model,
  response stability), **state-only BMC depth 24 pass** (SWMR +
  directory consistency, datapath out of the cone), **cover depth
  20 pass** (M, E, S/S sharing, and stored-data load all reached).
  Bounded checking, not an unbounded proof — deeper unrolling
  explodes on the 64-entry directory/SRAM.

## Limits

One transaction at a time, two agents, one word per line, no byte enables,
no atomics, no snoop filter, formal checking bounded (above), routed
timing core-only via an OOC shell (no board). Multiple outstanding
transactions were considered and deliberately not added: they would need
MSHRs, per-line locking/ordering and a reworked oracle and formal model,
which is a different design point from this serialized core. The value
here is a correct, checked protocol core that could be widened — not a
production cache.
