#!/usr/bin/env python3
"""Offline analysis of a `thermalforge sweep` CSV: which temperature metric responds to the
fans, and how noisy is it? Stdlib only. Usage: analyze_sweep.py sweep.csv"""
import csv, statistics, sys
from collections import defaultdict

FLOOR = 40.05

def f(x):
    try:
        return float(x)
    except (TypeError, ValueError):
        return None

def metrics(row, keys):
    cpu = {k: f(row[k]) for k in keys if (k.startswith("TC") or k.startswith("Tp")) and f(row.get(k)) is not None}
    valid = {k: v for k, v in cpu.items() if v > FLOOR and v < 130}
    tp = sorted((v for k, v in valid.items() if k.startswith("Tp")), reverse=True)
    allv = sorted(valid.values(), reverse=True)
    gpu = [f(row[k]) for k in keys if (k.startswith("TG") or k.startswith("Tg")) and f(row.get(k)) and FLOOR < f(row[k]) < 130]
    out = {}
    out["hotspot_max"] = allv[0] if allv else None
    out["tp_max"] = tp[0] if tp else None
    out["tp_2nd"] = tp[1] if len(tp) > 1 else None
    out["top3_mean"] = sum(allv[:3]) / 3 if len(allv) >= 3 else None
    out["tp_median"] = statistics.median(tp) if tp else None
    out["TCMb"] = valid.get("TCMb")
    out["TCDX"] = valid.get("TCDX")
    out["gpu_max"] = max(gpu) if gpu else None
    out["n_valid_tp"] = len(tp)
    return out

def main(path):
    rows = list(csv.DictReader(open(path)))
    keys = [k for k in rows[0].keys() if k not in ("ts", "phase", "fan_pct", "threads", "pressure", "fan0_rpm", "fan1_rpm", "fan_mode")]
    print(f"{len(rows)} samples, {len(keys)} temperature keys")
    by_phase = defaultdict(list)
    for r in rows:
        by_phase[r["phase"]].append(r)
    print("phases:", {k: len(v) for k, v in by_phase.items()})

    # ladder summary
    lad = defaultdict(list)
    for r in by_phase.get("ladder", []):
        lad[int(r["threads"])].append(r)
    print("\nLADDER (fans 100%): per thread count, median of last half")
    for n in sorted(lad):
        tail = lad[n][len(lad[n]) // 2:]
        m = [metrics(r, keys) for r in tail]
        hs = [x["hotspot_max"] for x in m if x["hotspot_max"] is not None]
        mb = [x["TCMb"] for x in m if x["TCMb"] is not None]
        pr = max(int(r["pressure"]) for r in lad[n])
        print(f"  {n:2d} threads: hotspot median {statistics.median(hs) if hs else float('nan'):5.1f}   TCMb median {statistics.median(mb) if mb else float('nan'):5.1f}   worst pressure {pr}")

    # sweep levels
    levels = []
    cur = None
    for r in rows:
        if r["phase"] in ("sweep", "drift"):
            tag = (r["phase"], r["fan_pct"])
            if cur is None or cur[0] != tag:
                cur = [tag, []]
                levels.append(cur)
            cur[1].append(r)
    print("\nSWEEP levels (last 60 s of each dwell):")
    cands = ["hotspot_max", "tp_max", "tp_2nd", "top3_mean", "tp_median", "TCMb", "TCDX", "gpu_max"]
    table = {}
    for (phase, pct), rs in levels:
        n_tail = max(1, int(60 / 2))
        tail = rs[-n_tail:]
        ms = [metrics(r, keys) for r in tail]
        rpm = statistics.median([f(r["fan0_rpm"]) or 0 for r in tail])
        thr = tail[-1]["threads"]
        row = {}
        for c in cands:
            vals = [m[c] for m in ms if m[c] is not None]
            if len(vals) >= 3:
                med = statistics.median(vals)
                mad = statistics.median([abs(v - med) for v in vals])
                row[c] = (med, mad, len(vals) / len(ms))
            else:
                row[c] = (None, None, len(vals) / len(ms))
        table[(phase, pct)] = row
        pres = max(int(r["pressure"]) for r in rs)
        print(f"  {phase:5s} fan {float(pct)*100:4.0f}%  rpm~{rpm:5.0f}  threads {thr:>2s}  pressure<= {pres}   " +
              "  ".join(f"{c}={row[c][0]:.1f}" if row[c][0] is not None else f"{c}=n/a" for c in cands))

    sweeps = [(k, v) for k, v in table.items() if k[0] == "sweep"]
    if len(sweeps) >= 2:
        hi, lo = sweeps[0][1], sweeps[-1][1]
        print("\nFAN AUTHORITY (100% minus lowest level) vs NOISE (MAD of the 60 s window, worst level):")
        print(f"  {'metric':12} {'delta C':>8} {'noise MAD':>10} {'delta/noise':>12} {'valid frac':>11}")
        for c in cands:
            if hi[c][0] is None or lo[c][0] is None:
                print(f"  {c:12} n/a")
                continue
            delta = lo[c][0] - hi[c][0]
            noise = max(v[c][1] for _, v in sweeps if v[c][1] is not None) or 0.05
            vf = min(v[c][2] for _, v in sweeps)
            print(f"  {c:12} {delta:8.1f} {noise:10.2f} {delta / max(noise, 0.05):12.1f} {vf:11.2f}")
        print("\nMONOTONIC? (temperature should rise as fans drop) and DRIFT (last 100% minus first 100%):")
        first = sweeps[0][1]
        drift = [(k, v) for k, v in table.items() if k[0] == "drift"]
        for c in cands:
            temps = [v[c][0] for _, v in sweeps]
            if None in temps:
                continue
            mono = all(b >= a - 0.5 for a, b in zip(temps, temps[1:]))
            d = (drift[0][1][c][0] - first[c][0]) if drift and drift[0][1][c][0] is not None else None
            print(f"  {c:12} monotonic={mono!s:5} temps={['%.1f' % t for t in temps]}  drift={'%.1f' % d if d is not None else 'n/a'}")

if __name__ == "__main__":
    main(sys.argv[1])
