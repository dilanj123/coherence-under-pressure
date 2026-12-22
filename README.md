# Coherence Under Pressure

Directory-based MESI cache coherence in SystemVerilog: two agents,
two private write-back caches, one directory, backing SRAM. GetS/
GetM, invalidate/ack, dirty intervention, writeback and silent
E→M, checked against a Python oracle. MSI was the first milestone;
with the Exclusive state this is the full MESI version.

Not a CPU, a NoC or CHI. The directory runs one transaction at a
time, so per-line order is exactly acceptance order.

## RTL diagram

Blue = datapath, orange = control, green = memory/state, purple = output, grey = external.

```mermaid
flowchart LR
    A0["agent 0<br/>load/store/evict"]:::ext <--> C0["private cache 0<br/>4 sets x 2 ways"]:::mem
    A1["agent 1<br/>load/store/evict"]:::ext <--> C1["private cache 1<br/>4 sets x 2 ways"]:::mem
    C0 <-->|"GetS/GetM/Upgrade"| DIR["directory<br/>state + sharers + FSM"]:::ctrl
    C1 <-->|"GetS/GetM/Upgrade"| DIR
    DIR -->|"Inv / Fwd"| C0
    DIR -->|"Inv / Fwd"| C1
    DIR <--> SRAM["backing SRAM<br/>64 lines"]:::mem
    DIR -. "events" .-> CNT["counters"]:::out
    classDef data fill:#dbeafe,stroke:#2563eb,color:#1e3a8a
    classDef ctrl fill:#ffedd5,stroke:#ea580c,color:#7c2d12
    classDef mem fill:#dcfce7,stroke:#16a34a,color:#14532d
    classDef out fill:#f3e8ff,stroke:#9333ea,color:#581c87
    classDef ext fill:#f3f4f6,stroke:#6b7280,color:#111827
```

## Spec

- 64 lines, 6-bit addresses (index `addr[1:0]`, tag `addr[5:2]`).
  Each cache: 4 sets × 2 ways, write-back, LRU, one 32-bit word
  per line. Memory resets to `0xA500_0000 | addr`.
- Per agent: `req_valid/ready`, `req_op` (0 load, 1 store,
  2 evict), `req_addr`, `req_wdata`; `resp_valid/ready`,
  `resp_data`, `resp_hit`. Single clock, active-low reset.
- Load miss = GetS: granted E if no other copy exists, else S;
  an E/M owner is forwarded the request, downgrades to S, and
  dirty data is written back (intervention) before the grant.
  Store miss = GetM: peer copy invalidated (Inv/Ack), filled M.
  Store hit in S = Upgrade; in E it goes silently to M. A miss
  first evicts its victim way if occupied.
- `msg_valid/code/sender` traces one transport message per cycle
  and `cnt_*` counters total each event; both match the oracle.

## Layout

- `rtl/coherence_top.sv` — wiring only
- `rtl/directory.sv` — directory state/sharers + transaction FSM
- `rtl/private_cache.sv` — one 4×2 cache (×2)
- `rtl/backing_sram.sv`, `rtl/coherence_counters.sv`,
  `rtl/coherence_pkg.sv`
- `model/` — Python oracle + self-tests
- `tb/` — cocotb tests vs oracle
- `formal/` — scoped SymbiYosys BMC + cover
- `flow/ecp5/` — ECP5 place-and-route (OOC shell)

## Run

Needs OSS CAD Suite and a Python venv (`OSS=`/`VENV=` override).

```bash
make oracle sim lint synth route formal
```

## Results (measured locally, 22 Dec 2026)

- Oracle 7/7, cocotb 5/5 (directed walk, conflicts, simultaneous
  requests + backpressure, 5,000 seeded random ops vs oracle with
  all 13 counters compared, negative control), lint clean.
- Yosys `synth_ecp5`: 5,834 LUT4 / 3,259 FF, bare top.
- ECP5 route (OOC shell, LFE5U-25F, seed 1): **72.45 MHz vs
  50 MHz constraint**, 5,163/24,288 COMB, 3,596 FF. Core timing
  only, no board claim.
- Formal: all-properties BMC depth 12, state-only depth 24 and
  cover depth 20 pass. Bounded checking, not an unbounded proof.

## Limits

One transaction at a time, two agents, one word per line, no byte
enables or atomics. Multiple outstanding transactions would need
MSHRs and a reworked oracle/formal model — a different design
point, deliberately not added.
