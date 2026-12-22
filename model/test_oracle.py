import random
import unittest

from coherence_oracle import Oracle, reset_data


class TestOracle(unittest.TestCase):
    def run_ops(self, ops):
        o = Oracle()
        out = [o.op(*op) for op in ops]
        o.check_invariants()
        return o, out

    def test_exclusive_then_silent_store(self):
        o, out = self.run_ops([(0, "load", 5), (0, "store", 5, 0xAA)])
        self.assertEqual(out, [(reset_data(5), False), (0xAA, True)])
        self.assertEqual(o.counts["exclusive_grant"], 1)
        self.assertEqual(o.counts["silent_em"], 1)
        self.assertEqual(o.counts["inv"], 0)

    def test_dirty_intervention_on_gets(self):
        o, out = self.run_ops([(0, "store", 5, 0xAA), (1, "load", 5)])
        self.assertEqual(out[1], (0xAA, False))       # peer's dirty data
        self.assertEqual(o.mem[5], 0xAA)              # written back
        self.assertEqual(o.counts["intervention"], 1)
        self.assertEqual(o.directory[5][0], "S")

    def test_upgrade_invalidates_peer(self):
        o, out = self.run_ops([(0, "load", 5), (1, "load", 5),
                               (0, "store", 5, 7), (1, "load", 5)])
        self.assertEqual(out[3], (7, False))
        self.assertEqual(o.counts["upgrade"], 1)
        self.assertEqual(o.counts["inv"], 1)
        self.assertEqual(o.counts["inv_ack"], 1)

    def test_getm_invalidates_dirty_owner(self):
        o, out = self.run_ops([(0, "store", 9, 0x11), (1, "store", 9, 0x22),
                               (0, "load", 9)])
        self.assertEqual(out[2], (0x22, False))
        self.assertEqual(o.counts["getm"], 2)
        self.assertEqual(o.counts["inv"], 1)

    def test_conflict_eviction_writes_back(self):
        # Addrs 0, 4, 8 share set 0; third fill evicts LRU (addr 0, dirty).
        o, out = self.run_ops([(0, "store", 0, 0xD0), (0, "store", 4, 0xD4),
                               (0, "load", 8), (1, "load", 0)])
        self.assertEqual(out[3], (0xD0, False))
        self.assertGreaterEqual(o.counts["writeback"], 1)

    def test_explicit_evict(self):
        o, out = self.run_ops([(0, "store", 3, 0x33), (0, "evict", 3),
                               (0, "evict", 3), (1, "load", 3)])
        self.assertEqual(out[1], (0x33, True))
        self.assertEqual(out[2], (0, False))
        self.assertEqual(out[3], (0x33, False))

    def test_random_invariants(self):
        rng = random.Random(20261222)
        o = Oracle()
        for i in range(2000):
            kind = rng.choice(["load", "load", "store", "store", "evict"])
            o.op(rng.randrange(2), kind, rng.randrange(16),
                 rng.getrandbits(32))
            if i % 100 == 0:
                o.check_invariants()
        o.check_invariants()


if __name__ == "__main__":
    unittest.main()
