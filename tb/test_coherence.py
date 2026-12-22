"""Cocotb tests: RTL vs the Python oracle, op by op and counter by counter."""
import random
import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "model"))
from coherence_oracle import Oracle  # noqa: E402

OPS = {"load": 0, "store": 1, "evict": 2}
COUNTERS = ["gets", "getm", "upgrade", "inv", "inv_ack", "fwd",
            "intervention", "writeback", "exclusive_grant", "silent_em",
            "clean_evict", "hit", "miss"]


class Dut:
    def __init__(self, dut):
        self.dut = dut
        self.msgs = []

    async def reset(self):
        d = self.dut
        for a in (0, 1):
            getattr(d, f"req{a}_valid").value = 0
            getattr(d, f"resp{a}_ready").value = 0
        d.rst_n.value = 0
        for _ in range(3):
            await RisingEdge(d.clk)
        await FallingEdge(d.clk)
        d.rst_n.value = 1
        self.msgs.clear()

    async def monitor(self):
        while True:
            await FallingEdge(self.dut.clk)
            if int(self.dut.msg_valid.value):
                self.msgs.append((int(self.dut.msg_code.value),
                                  int(self.dut.msg_sender.value)))

    def set_req(self, agent, kind, addr, wdata=0):
        d = self.dut
        getattr(d, f"req{agent}_op").value = OPS[kind]
        getattr(d, f"req{agent}_addr").value = addr
        getattr(d, f"req{agent}_wdata").value = wdata
        getattr(d, f"req{agent}_valid").value = 1

    def clear_req(self, agent):
        getattr(self.dut, f"req{agent}_valid").value = 0

    async def wait_accept(self, agent):
        d = self.dut
        for _ in range(100):
            # Ready may already be high in the cycle the request was driven.
            if int(getattr(d, f"req{agent}_ready").value):
                await RisingEdge(d.clk)      # handshake completes
                await FallingEdge(d.clk)
                self.clear_req(agent)
                return
            await FallingEdge(d.clk)
        raise AssertionError(f"agent {agent} request never accepted")

    async def wait_resp(self, agent, stall=0):
        d = self.dut
        for _ in range(100):
            await FallingEdge(d.clk)
            if int(getattr(d, f"resp{agent}_valid").value):
                data = int(getattr(d, f"resp{agent}_data").value)
                hit = bool(int(getattr(d, f"resp{agent}_hit").value))
                for _ in range(stall):       # valid/data must hold still
                    await FallingEdge(d.clk)
                    assert int(getattr(d, f"resp{agent}_valid").value)
                    assert int(getattr(d, f"resp{agent}_data").value) == data
                getattr(d, f"resp{agent}_ready").value = 1
                await RisingEdge(d.clk)
                await FallingEdge(d.clk)
                getattr(d, f"resp{agent}_ready").value = 0
                return data, hit
        raise AssertionError(f"agent {agent} response never arrived")

    async def op(self, agent, kind, addr, wdata=0, stall=0):
        await FallingEdge(self.dut.clk)
        self.set_req(agent, kind, addr, wdata)
        await Timer(1, unit="ns")  # let combinational ready settle
        await self.wait_accept(agent)
        return await self.wait_resp(agent, stall=stall)

    def counters(self):
        return {name: int(getattr(self.dut, f"cnt_{name}").value)
                for name in COUNTERS}


def check(got, expected, what):
    if got != expected:
        raise AssertionError(f"{what}: RTL {got} != oracle {expected}")


async def run_ops(dut, oracle, ops):
    for agent, kind, addr, *rest in ops:
        wdata = rest[0] if rest else 0
        got = await dut.op(agent, kind, addr, wdata)
        check(got, oracle.op(agent, kind, addr, wdata),
              f"agent{agent} {kind} @{addr}")
    oracle.check_invariants()
    check(dut.counters(), oracle.counts, "counters")


async def start(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    d = Dut(dut)
    cocotb.start_soon(d.monitor())
    await d.reset()
    return d


@cocotb.test()
async def directed_mesi_walk(dut):
    d, o = await start(dut), Oracle()
    await run_ops(d, o, [
        (0, "load", 5),              # GetS, nobody else -> Exclusive grant
        (0, "store", 5, 0xAA),       # silent E->M, no message
        (1, "load", 5),              # GetS vs M: fwd + dirty intervention
        (1, "store", 5, 0xBB),       # S upgrade: invalidate agent 0 + ack
        (0, "store", 5, 0xCC),       # GetM vs M: invalidate dirty owner
        (0, "evict", 5),             # explicit dirty evict -> writeback
        (1, "load", 5),              # reads the written-back value, gets E
        (0, "load", 5),              # GetS vs E: downgrade peer to S
        (0, "evict", 5),             # clean evict, peer stays S
        (1, "store", 5, 0xDD),       # upgrade with no peer copy: no inv
        (1, "evict", 9),             # evict absent line: no-op
    ])
    codes = [c for c, _ in d.msgs]
    for expected in (1, 2, 3, 4, 5, 6, 7, 8, 9, 10):  # every message kind
        assert expected in codes, f"message code {expected} never seen"
    assert o.counts["silent_em"] == 1 and o.counts["inv"] == o.counts["inv_ack"]


@cocotb.test()
async def conflict_eviction(dut):
    d, o = await start(dut), Oracle()
    # 0, 4, 8, 12 all map to set 0: fills evict LRU lines, dirty ones
    # write back, and the peer must still read the latest data.
    await run_ops(d, o, [
        (0, "store", 0, 0xD0), (0, "store", 4, 0xD4),
        (0, "load", 0),              # touch 0, so 4 becomes LRU
        (0, "store", 8, 0xD8),       # evicts dirty 4
        (1, "load", 4),              # must see 0xD4 from memory
        (0, "store", 12, 0xDC),      # evicts dirty 0
        (1, "load", 0),
        (1, "store", 0, 0xE0), (1, "store", 4, 0xE4),
        (1, "store", 8, 0xE8),       # agent 1 conflict, evicts its LRU
        (0, "load", 8), (0, "load", 12),
    ])


@cocotb.test()
async def simultaneous_requests_and_backpressure(dut):
    d, o = await start(dut), Oracle()
    # Both agents ask in the same cycle: exactly one is accepted first,
    # the other is backpressured (ready low) until the first completes.
    await FallingEdge(dut.clk)
    d.set_req(0, "store", 6, 0x60)
    d.set_req(1, "load", 6)
    await Timer(1, unit="ns")
    ready = [int(dut.req0_ready.value), int(dut.req1_ready.value)]
    assert sum(ready) == 1, f"expected one winner, ready={ready}"
    first = ready.index(1)
    second = 1 - first
    await d.wait_accept(first)
    # While the first transaction runs / its response stalls, agent two
    # must not be accepted.
    assert int(getattr(dut, f"req{second}_ready").value) == 0
    ops = {0: ("store", 6, 0x60), 1: ("load", 6, 0)}
    got = await d.wait_resp(first, stall=3)
    check(got, o.op(first, *ops[first]), "first simultaneous op")
    await d.wait_accept(second)
    got = await d.wait_resp(second)
    check(got, o.op(second, *ops[second]), "second simultaneous op")
    # Whoever stored, the load must return 0x60 (serialized order).
    check(d.counters(), o.counts, "counters")


@cocotb.test()
async def seeded_random_vs_oracle(dut):
    d = await start(dut)
    for seed, n_ops, addr_hi in [(20261222, 3000, 16), (7, 2000, 64)]:
        await d.reset()
        o = Oracle()
        rng = random.Random(seed)
        for i in range(n_ops):
            agent = rng.randrange(2)
            kind = rng.choice(["load", "load", "store", "store", "evict"])
            addr = rng.randrange(addr_hi)
            wdata = rng.getrandbits(32)
            got = await d.op(agent, kind, addr, wdata,
                             stall=rng.choice([0, 0, 0, 1, 2]))
            check(got, o.op(agent, kind, addr, wdata),
                  f"seed {seed} op {i}: agent{agent} {kind} @{addr}")
        o.check_invariants()
        check(d.counters(), o.counts, f"seed {seed} counters")
        dut._log.info(f"seed {seed}: {n_ops} ops, counts={o.counts}")


@cocotb.test()
async def negative_control(dut):
    d, o = await start(dut), Oracle()
    got = await d.op(0, "store", 5, 0xAA)
    expected = o.op(0, "store", 5, 0xAA)
    check(got, expected, "sanity")
    for bad in [(got[0] ^ 1, got[1]), (got[0], not got[1])]:
        try:
            check(got, bad, "corrupted")
        except AssertionError:
            pass
        else:
            raise AssertionError("checker accepted corrupted expectation")
    bad_counts = dict(o.counts, inv=o.counts["inv"] + 1)
    try:
        check(d.counters(), bad_counts, "corrupted counters")
    except AssertionError:
        pass
    else:
        raise AssertionError("counter checker accepted corrupted counts")
