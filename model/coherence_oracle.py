"""Reference model for Coherence Under Pressure.

One operation at a time (the RTL serializes the same way), so this is just
the MESI rules written plainly. Addresses are line addresses 0..63;
index = addr[1:0], tag = addr[5:2]. Each cache is 4 sets x 2 ways.
"""
from dataclasses import dataclass, field

I, S, E, M = "I", "S", "E", "M"
SETS, WAYS, LINES = 4, 2, 64


def reset_data(addr):
    return 0xA500_0000 | addr


@dataclass
class Way:
    state: str = I
    tag: int = 0
    data: int = 0


@dataclass
class Oracle:
    # cache[agent][set][way], lru[agent][set] = way to evict next
    cache: list = field(default_factory=lambda: [
        [[Way() for _ in range(WAYS)] for _ in range(SETS)] for _ in range(2)])
    lru: list = field(default_factory=lambda: [[0] * SETS for _ in range(2)])
    mem: list = field(default_factory=lambda: [reset_data(a) for a in range(LINES)])
    # directory[addr] = (state, sharers frozenset); E/M sharers is the owner
    directory: list = field(default_factory=lambda: [(I, frozenset())] * LINES)
    counts: dict = field(default_factory=lambda: dict.fromkeys(
        ["gets", "getm", "upgrade", "inv", "inv_ack", "fwd", "intervention",
         "writeback", "exclusive_grant", "silent_em", "clean_evict",
         "hit", "miss"], 0))

    # --- cache helpers -------------------------------------------------
    def _find(self, agent, addr):
        s, tag = addr % SETS, addr // SETS
        for w in range(WAYS):
            way = self.cache[agent][s][w]
            if way.state != I and way.tag == tag:
                return w, way
        return None, None

    def _victim(self, agent, addr):
        s = addr % SETS
        for w in range(WAYS):                      # prefer an empty way
            if self.cache[agent][s][w].state == I:
                return w
        return self.lru[agent][s]

    def _touch(self, agent, addr, way):
        self.lru[agent][addr % SETS] = 1 - way

    def _dir_drop(self, agent, addr):
        state, sharers = self.directory[addr]
        sharers = sharers - {agent}
        self.directory[addr] = (S if sharers else I, sharers)

    def _evict_way(self, agent, addr):
        """Remove the line at addr from agent's cache (must be present)."""
        w, way = self._find(agent, addr)
        if way.state == M:
            self.mem[addr] = way.data
            self.counts["writeback"] += 1
        else:
            self.counts["clean_evict"] += 1
        way.state = I
        self._dir_drop(agent, addr)
        return way.data

    def _make_room(self, agent, addr):
        """Evict the victim way if the incoming line needs its slot."""
        w = self._victim(agent, addr)
        victim = self.cache[agent][addr % SETS][w]
        if victim.state != I:
            self._evict_way(agent, victim.tag * SETS + addr % SETS)
        return w

    def _fill(self, agent, addr, state, data):
        w = self._victim(agent, addr)   # slot freed by _make_room / empty
        way = self.cache[agent][addr % SETS][w]
        way.state, way.tag, way.data = state, addr // SETS, data
        self._touch(agent, addr, w)

    def _invalidate_other(self, agent, addr):
        other = 1 - agent
        _, way = self._find(other, addr)
        if way is not None:
            if way.state == M:          # dirty data goes back to memory
                self.mem[addr] = way.data
                self.counts["writeback"] += 1
                self.counts["intervention"] += 1
                self.counts["fwd"] += 1
            elif way.state == E:
                self.counts["fwd"] += 1
            way.state = I
            self.counts["inv"] += 1
            self.counts["inv_ack"] += 1
        self.directory[addr] = (I, frozenset())

    # --- operations ----------------------------------------------------
    def op(self, agent, kind, addr, wdata=0):
        """kind: 'load' | 'store' | 'evict'. Returns (rdata, hit)."""
        assert agent in (0, 1) and 0 <= addr < LINES
        w, way = self._find(agent, addr)
        hit = way is not None
        self.counts["hit" if hit else "miss"] += 1

        if kind == "evict":
            return (self._evict_way(agent, addr), True) if hit else (0, False)

        if hit:
            self._touch(agent, addr, w)
            if kind == "load":
                return way.data, True
            if way.state == E:                       # silent E -> M
                self.counts["silent_em"] += 1
                way.state = M
                self.directory[addr] = (M, frozenset({agent}))
            elif way.state == S:                     # upgrade: invalidate peer
                self.counts["upgrade"] += 1
                self._invalidate_other(agent, addr)
                way.state = M
                self.directory[addr] = (M, frozenset({agent}))
            way.data = wdata & 0xFFFF_FFFF
            return way.data, True

        # Miss: free a slot first, then ask the directory.
        self._make_room(agent, addr)
        other = 1 - agent
        _, peer = self._find(other, addr)

        if kind == "load":                           # GetS
            self.counts["gets"] += 1
            if peer is not None and peer.state == M:  # dirty intervention
                self.mem[addr] = peer.data
                self.counts["writeback"] += 1
                self.counts["intervention"] += 1
                self.counts["fwd"] += 1
                peer.state = S
            elif peer is not None and peer.state == E:
                self.counts["fwd"] += 1
                peer.state = S
            data = self.mem[addr]
            if peer is None:                         # nobody else: Exclusive
                self.counts["exclusive_grant"] += 1
                self._fill(agent, addr, E, data)
                self.directory[addr] = (E, frozenset({agent}))
            else:
                self._fill(agent, addr, S, data)
                _, sharers = self.directory[addr]
                self.directory[addr] = (S, sharers | {agent})
            return data, False

        # Store miss: GetM, invalidate any peer copy, fill Modified.
        self.counts["getm"] += 1
        self._invalidate_other(agent, addr)
        self._fill(agent, addr, M, wdata & 0xFFFF_FFFF)
        self.directory[addr] = (M, frozenset({agent}))
        return wdata & 0xFFFF_FFFF, False

    def check_invariants(self):
        for addr in range(LINES):
            holders = {}
            for agent in (0, 1):
                _, way = self._find(agent, addr)
                if way is not None:
                    holders[agent] = way
            states = [w.state for w in holders.values()]
            assert states.count(M) <= 1 and states.count(E) <= 1
            if M in states or E in states:
                assert len(holders) == 1, f"addr {addr}: {states}"
            if len({w.data for w in holders.values()}) > 1:
                raise AssertionError(f"addr {addr}: holders disagree")
            dstate, sharers = self.directory[addr]
            assert sharers == frozenset(holders), f"addr {addr} directory"
            expect = (M if M in states else E if E in states
                      else S if states else I)
            assert dstate == expect, f"addr {addr} dir state"
            if states and M not in states:   # clean copies match memory
                assert next(iter(holders.values())).data == self.mem[addr]
