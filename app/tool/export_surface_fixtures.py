#!/usr/bin/env python3
"""Expected signal-map results for the app's Dart port, from the Python.

Writes made-up pulse logs near NAU, Flagstaff, to
app/test/fixtures/surface/<case>.csv, runs the frozen Python reference
(python/fieldreview.py's review(), python/analysis.py) on each one unchanged,
and writes what it found to <case>.expected.json: the pulses selected, the
grid (spacing, origin, every cell), the gradient bearing, the peaks and
lobes, the quality flags, and the signal floor at 3, 10 and 30 dB.

    python3 app/tool/export_surface_fixtures.py
    python3 app/tool/export_surface_fixtures.py --review LOG TAG [T0 T1 A0 A1]

The second form prints the same answer for one log, read in place (the
opt-in real-log comparison uses it; nothing it reads is written anywhere).

Positions get a little jitter, as GPS has: a perfectly regular lawnmower
puts four pulses on one circle, where the Delaunay triangulation is not
unique and two correct implementations can interpolate differently.
Pulses at exactly one position are another matter: build_grid merges them
(the repeated_positions case).
"""

import json
import math
import os
import sys

import numpy as np

APP = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PY = os.path.join(os.path.dirname(APP), "python")
sys.path.insert(0, PY)

import fieldreview  # noqa: E402
import geodesy  # noqa: E402
from readpulsetable import read_pulse_table  # noqa: E402

OUT = os.path.join(APP, "test", "fixtures", "surface")
HOME = (35.1790, -111.6540, 0.0)     # made up, NAU campus
HEADER = ("# 7, tag_id, frequency_hz, start_time_seconds, predict_next_start_seconds, "
          "snr, stft_score, group_seq_counter, group_ind, group_snr, noise_psd, "
          "detection_status, confirmed_status, latitude, longitude, altitude_rel, "
          "roll_deg, pitch_deg, yaw_deg, antenna_offset")
FLOORS = (3.0, 10.0, 30.0)


def lawnmower(n_lines=6, per_line=40, spacing=10.0, line_gap=50.0, seed=1):
    """Positions (east, north) of a jittered lawnmower, in flight order."""
    rng = np.random.default_rng(seed)
    xe, yn = [], []
    for line in range(n_lines):
        along = np.arange(per_line) * spacing
        if line % 2:
            along = along[::-1]
        xe.extend(along)
        yn.extend([line * line_gap] * per_line)
    xe = np.asarray(xe) + rng.uniform(-1.5, 1.5, len(xe))
    yn = np.asarray(yn) + rng.uniform(-1.5, 1.5, len(yn))
    return xe, yn


def climb_cruise_descend(n, cruise=60.0, rate=4.0):
    i = np.arange(n)
    return np.clip(np.minimum(i * rate, (n - 1 - i) * rate), 0.0, cruise)


def source(xe, yn, x0, y0, peak=45.0, slope=0.08):
    return peak - slope * np.hypot(xe - x0, yn - y0)


def write_log(path, rows):
    with open(path, "w") as f:
        f.write(HEADER + "\n")
        for r in rows:
            f.write(", ".join(r) + "\n")


def rows_for(t, tag, snr, conf, xe, yn, alt):
    lat, lon, _ = geodesy.enu2geo(xe, yn, alt, HOME)
    out = []
    for k in range(len(t)):
        s = "nan" if not np.isfinite(snr[k]) else "%.6f" % snr[k]
        # A detection score that varies, so it has a surface of its own.
        score = "nan" if not np.isfinite(snr[k]) else "%.6f" % (0.05 + snr[k] / 100.0)
        out.append(["7", str(tag), "150000000", "%.6f" % t[k], "%.6f" % (t[k] + 1.5), s,
                    score, "0", "0", "0", "1e-10", "1", str(int(conf[k])),
                    "%.8f" % lat[k], "%.8f" % lon[k], "%.3f" % alt[k],
                    "0", "0", "0", "0"])
    return out


def make_cases():
    """(name, log name, rows, review keyword arguments) for every case."""
    cases = []
    rng = np.random.default_rng(7)

    # One lobe, a climb and a descent, a second tag, a few unconfirmed and
    # one with no signal strength (movmean skips it, as MATLAB's omitnan).
    xe, yn = lawnmower(seed=1)
    n = xe.size
    t = 1797652000.0 + 1.5 * np.arange(n)
    alt = climb_cruise_descend(n)
    snr = source(xe, yn, 250.0, 120.0, slope=0.15) + 0.3 * rng.standard_normal(n)
    snr[37] = np.nan
    conf = np.ones(n)
    conf[[5, 90, 91, 200]] = 0
    rows = rows_for(t, 42, snr, conf, xe, yn, alt)
    xe7, yn7 = lawnmower(n_lines=2, per_line=20, spacing=20.0, seed=3)
    t7 = 1797652000.7 + 3.0 * np.arange(xe7.size)
    rows += rows_for(t7, 7, source(xe7, yn7, 50.0, 20.0, peak=30.0),
                     np.ones(xe7.size), xe7, yn7, np.full(xe7.size, 60.0))
    rows.sort(key=lambda r: float(r[3]))
    cases.append(("one_lobe", "one_lobe", rows, dict(tag_id=42)))
    # The same log with time and altitude bounds that land exactly on
    # pulses, so the inclusive edges are tested.
    cases.append(("one_lobe_bounded", "one_lobe", rows,
                  dict(tag_id=42, time_range=(float(t[15]), float(t[n - 16])),
                       alt_range=(60.0, 60.0))))
    cases.append(("one_lobe_altitude_only", "one_lobe", rows,
                  dict(tag_id=42, alt_range=(20.0, 60.0))))
    # The settings menu's smoothing and grid spacing (fieldreview.review's
    # smooth and grid_res).
    cases.append(("one_lobe_smooth1", "one_lobe", rows, dict(tag_id=42, smooth=1)))
    cases.append(("one_lobe_smooth3_grid8", "one_lobe", rows,
                  dict(tag_id=42, smooth=3, grid_res=8.0)))
    cases.append(("one_lobe_smooth10_grid2", "one_lobe", rows,
                  dict(tag_id=42, smooth=10, grid_res=2.0)))
    cases.append(("one_lobe_all_pulses", "one_lobe", rows,
                  dict(tag_id=42, confirmed_only=False)))

    # Two lobes 3 dB apart: both reported.
    xe, yn = lawnmower(n_lines=7, per_line=45, seed=2)
    n = xe.size
    t = 1797653000.0 + 1.5 * np.arange(n)
    snr = np.maximum(source(xe, yn, 90.0, 150.0, peak=45.0, slope=0.15),
                     source(xe, yn, 340.0, 150.0, peak=42.0, slope=0.15))
    snr = snr + 0.2 * rng.standard_normal(n)
    cases.append(("two_lobes", "two_lobes", rows_for(t, 3, snr, np.ones(n), xe, yn,
                                        np.full(n, 50.0)), dict()))

    # The source beyond the east edge: the peak is on the edge.
    xe, yn = lawnmower(n_lines=5, seed=4)
    n = xe.size
    t = 1797654000.0 + 1.5 * np.arange(n)
    snr = source(xe, yn, 520.0, 100.0) + 0.3 * rng.standard_normal(n)
    cases.append(("on_edge", "on_edge", rows_for(t, 5, snr, np.ones(n), xe, yn,
                                      np.full(n, 60.0)), dict()))

    # A position feed slower than the pulse rate: every position held for
    # three pulses, each with its own signal strength. The grid merges them
    # into one point at their mean (analysis.build_grid, 2026-12-19).
    xe, yn = lawnmower(n_lines=5, per_line=20, spacing=20.0, seed=6)
    xe, yn = np.repeat(xe, 3), np.repeat(yn, 3)
    n = xe.size
    t = 1797654500.0 + 1.0 * np.arange(n)
    snr = source(xe, yn, 180.0, 90.0, slope=0.12) + 1.0 * rng.standard_normal(n)
    cases.append(("repeated_positions", "repeated_positions",
                  rows_for(t, 11, snr, np.ones(n), xe, yn, np.full(n, 60.0)), dict()))

    # Nothing but noise: a weak surface.
    xe, yn = lawnmower(n_lines=4, seed=5)
    n = xe.size
    t = 1797655000.0 + 1.5 * np.arange(n)
    snr = 12.0 + 1.5 * rng.standard_normal(n)
    cases.append(("weak", "weak", rows_for(t, 9, snr, np.ones(n), xe, yn,
                                   np.full(n, 60.0)), dict()))
    return cases


def _num(v):
    if v is None:
        return None
    v = float(v)
    return v if math.isfinite(v) else None


def answer(table, kw):
    """What the Python found, for the Dart test to match."""
    kw = dict(kw)
    kw.setdefault("trim", False)
    r = fieldreview.review(table, floor_db=10.0, **kw)
    X, Y, grid = r["arrays"]["X"], r["arrays"]["Y"], r["arrays"]["grid"]
    from analysis import select_pulses
    sel = select_pulses(table, tag_id=r["filter"]["tag_id"],
                        confirmed_only=r["filter"]["confirmed_only"],
                        time_range=r["filter"]["time_range_s"],
                        alt_range=r["filter"]["alt_range"])
    out = {
        "review": {k: (list(v) if isinstance(v, tuple) else v) for k, v in kw.items()},
        "tag_id": r["filter"]["tag_id"],
        "confirmed_only": r["filter"]["confirmed_only"],
        "time_range_s": r["filter"]["time_range_s"],
        "alt_range": r["filter"]["alt_range"],
        "selected": [int(i) for i in np.flatnonzero(sel)],
        "home": r["home"],
        "smooth": r["smooth"],
        "grid": None,
        "bearing": {k: _num(r["bearing"].get(k))
                    for k in ("deg", "confidence", "spread_deg", "anchor_lat", "anchor_lon")},
        "peaks": [],
        "quality": {k: (_num(v) if k != "weak" else v) for k, v in r["quality"].items()},
        "floors": {},
    }
    if grid is not None:
        out["grid"] = {
            "res_m": r["grid"]["res_m"], "rule_m": r["grid"]["rule_m"],
            "rule": r["grid"]["rule"], "step_m": _num(r["grid"]["step_m"]),
            "extent_m": _num(r["grid"]["extent_m"]),
            "x0": float(X[0, 0]), "y0": float(Y[0, 0]),
            "nx": int(grid.shape[1]), "ny": int(grid.shape[0]),
            "values": [_num(v) for v in grid.ravel()],
        }
        import analysis
        for db in FLOORS:
            _, info = analysis.signal_floor(grid, db, grid_res=r["grid"]["res_m"])
            out["floors"]["%g" % db] = {"level_db": info["level_db"],
                                       "cells_above": info["cells_above"],
                                       "coverage": info["coverage"]}
    # The other properties' surfaces, as python/pulseplotter.py maps its
    # Property: the selection's values, the same moving mean, build_grid at
    # the signal map's spacing.
    import analysis as an
    import geodesy as gd
    home = (r["home"][0], r["home"][1], 0.0)
    xe, yn, _ = gd.geo2enu(table.lat[sel], table.lon[sel], table.alt_rel[sel], home)
    time_sec = table.start_time_seconds - table.start_time_seconds[0]
    out["properties"] = {}
    for name, vals in (("score", table.stft_score[sel]), ("time", time_sec[sel]),
                       ("altitude", table.alt_rel[sel])):
        v = an.movmean(np.asarray(vals, dtype=float), r["smooth"])
        _, _, g, _ = an.build_grid(xe, yn, v, r["grid"]["res_m"]) if out["grid"] else (0, 0, None, 0)
        out["properties"][name] = None if g is None else {
            "nx": int(g.shape[1]), "ny": int(g.shape[0]),
            "values": [_num(x) for x in g.ravel()]}
    for p in r["peaks"]:
        out["peaks"].append({k: (_num(p[k]) if isinstance(p[k], float) else p[k])
                             for k in ("row", "col", "x", "y", "value", "prominence",
                                       "saddle", "rank", "edge_cells", "on_edge",
                                       "below_db", "distance_m", "bearing_deg",
                                       "lat", "lon", "below_floor")})
    return out


def snr_range_selections():
    """python/pulseplotter.py's SNR Range with the field review's other
    filters: select_pulses(...) & (snr >= lo) & (snr <= hi), inclusive, NaN
    failing. Bounds land exactly on pulses' values to test the edges."""
    from analysis import select_pulses
    table, _ = read_pulse_table(os.path.join(OUT, "one_lobe.csv"))
    tag = table.tag_id == 42
    snr = table.snr[tag & np.isfinite(table.snr)]
    cases = []
    for lo, hi in ((float(np.sort(snr)[20]), float(np.sort(snr)[-20])),
                   (float(np.median(snr)), float(np.max(snr))),
                   (float(np.min(snr)), float(np.min(snr)))):
        base = select_pulses(table, tag_id=42, confirmed_only=True)
        keep = base & (table.snr >= lo) & (table.snr <= hi)
        cases.append({"snr_range": [lo, hi], "selected": [int(i) for i in np.flatnonzero(keep)]})
    with open(os.path.join(OUT, "one_lobe.snr_range.json"), "w") as f:
        json.dump({"log": "one_lobe.csv", "tag_id": 42, "cases": cases}, f)


def main():
    if len(sys.argv) >= 4 and sys.argv[1] == "--review":
        table, _ = read_pulse_table(sys.argv[2])
        kw = {"tag_id": float(sys.argv[3])}
        if len(sys.argv) == 8:
            kw["time_range"] = (float(sys.argv[4]), float(sys.argv[5]))
            kw["alt_range"] = (float(sys.argv[6]), float(sys.argv[7]))
        json.dump(answer(table, kw), sys.stdout)
        return
    os.makedirs(OUT, exist_ok=True)
    for name, log, rows, kw in make_cases():
        path = os.path.join(OUT, log + ".csv")
        write_log(path, rows)
        table, _ = read_pulse_table(path)
        a = dict(log=log + ".csv", **answer(table, kw))
        with open(os.path.join(OUT, name + ".expected.json"), "w") as f:
            json.dump(a, f)
        a = json.load(open(os.path.join(OUT, name + ".expected.json")))
        g = a["grid"]
        print("%-24s %4d selected, grid %s, %d peak(s)%s" % (
            name, len(a["selected"]),
            "%dx%d at %.2f m (%s)" % (g["nx"], g["ny"], g["res_m"], g["rule"]) if g else "none",
            len(a["peaks"]),
            ", weak" if a["quality"].get("weak") else ""))
    snr_range_selections()


if __name__ == "__main__":
    main()
