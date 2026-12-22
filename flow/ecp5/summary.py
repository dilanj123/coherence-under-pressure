#!/usr/bin/env python3
"""Headline numbers from a nextpnr-ecp5 --report JSON + log.

nextpnr does not emit WNS/TNS directly, so slack vs the target is
derived from achieved Fmax; critical-path endpoints come from the
JSON report.
"""
import json
import re
import sys
from pathlib import Path

report = json.loads(Path(sys.argv[1]).read_text())
log = Path(sys.argv[2]).read_text(errors="replace")

print("== utilisation (routed, OOC shell included) ==")
for cell, u in sorted(report.get("utilization", {}).items()):
    if u.get("used"):
        print(f"  {cell}: {u['used']} / {u['available']} "
              f"({100.0 * u['used'] / u['available']:.1f}%)")

print("== clocks ==")
for name, c in report.get("fmax", {}).items():
    achieved, constraint = c["achieved"], c["constraint"]
    period_a, period_c = 1000.0 / achieved, 1000.0 / constraint
    print(f"  {name}: achieved Fmax {achieved:.2f} MHz "
          f"(period {period_a:.3f} ns) vs constraint {constraint:.2f} MHz "
          f"({period_c:.3f} ns); slack {period_c - period_a:+.3f} ns "
          f"({'MET' if achieved >= constraint else 'NOT MET'})")

for cp in report.get("critical_paths", []):
    if cp.get("from") == cp.get("to") and cp.get("path"):
        first, last = cp["path"][0], cp["path"][-1]
        total = sum(step["delay"] for step in cp["path"])
        logic = sum(s["delay"] for s in cp["path"] if s["type"] == "logic")
        print(f"== critical path (post-route, {cp['from']}) ==")
        print(f"  source:      {first['from']['cell']}.{first['from']['port']}")
        print(f"  destination: {last['to']['cell']}.{last['to']['port']}")
        print(f"  total delay: {total:.2f} ns "
              f"({logic:.2f} logic / {total - logic:.2f} routing)")

freqs = re.findall(r"Max frequency for clock.*", log)
if freqs:
    print("  pre-route estimate:", freqs[0].strip())
    print("  post-route:        ", freqs[-1].strip())
