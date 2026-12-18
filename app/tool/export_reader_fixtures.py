#!/usr/bin/env python3
"""The pulse log reader's answer key, from python/readpulsetable.py.

Two uses:

    python3 app/tool/export_reader_fixtures.py
        Writes made-up pulse logs, one for each header format and odd case
        found in TagTracker's real logs, to app/test/fixtures/pulse_logs/,
        then reads each with readpulsetable.py, unchanged, and writes what
        it returned beside it as <name>.expected.json.

    python3 app/tool/export_reader_fixtures.py --read <log>
    python3 app/tool/export_reader_fixtures.py --read-many < paths.txt
        Prints the same answer for any log to stdout and writes nothing;
        --read-many takes one path a line and prints one JSON answer a line.
        The opt-in test test/logs/real_logs_test.dart uses this to compare
        the Dart reader with the Python one on real logs read where they
        are, so no real log is ever copied into the repository.

**No real animal or tag data goes in the repository** (Michael,
2026-12-18). Every fixture here is generated below: positions are a
made-up survey pattern over Northern Arizona University, Flagstaff, and the
values are invented. Only the layouts copy real logs.

In the JSON every value is Python's repr of the float, so -inf and nan
survive, and a test can parse each back to the same double.
"""

import json
import math
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
APP = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(os.path.dirname(APP), "python"))

from readpulsetable import PulseLogError, read_pulse_table  # noqa: E402

OUT = os.path.join(APP, "test", "fixtures", "pulse_logs")

# Northern Arizona University's engineering lawn, roughly.
LAT0, LON0 = 35.1790, -111.6540

H_POSITION_X = ("# 7, tag_id, frequency_hz, start_time_seconds, "
                "predict_next_start_seconds, snr, stft_score, "
                "group_seq_counter, group_ind, group_snr, noise_psd, "
                "detection_status, confirmed_status, position_x, _y, _z, "
                "orientation_x, _y, _z, _w, antenna_offset")
H_LATITUDE = ("# 7, tag_id, frequency_hz, start_time_seconds, "
              "predict_next_start_seconds, snr, stft_score, "
              "group_seq_counter, group_ind, group_snr, noise_psd, "
              "detection_status, confirmed_status, latitude, longitude, "
              "altitude_rel, roll_deg, pitch_deg, yaw_deg, antenna_offset")
H_SLICE = ("# 20, collection_id, slice_id, tag_id, frequency_hz, "
           "cycle_counter, start_time_seconds, predict_next_start_seconds, "
           "snr, score_ratio, signal_psd, noise_psd, detection_status, "
           "confirmed_status, rate_state, candidate_id, latitude, longitude, "
           "altitude_rel, roll_deg, pitch_deg, yaw_deg, antenna_offset")
H_NUM = H_POSITION_X.replace("# 7,", "num,")
H_34 = H_POSITION_X + "".join(", extra_%d" % i for i in range(13))


def track(n, rng):
    """n points of a small lawnmower survey, about 200 m by 150 m."""
    pts = []
    for i in range(n):
        leg, along = divmod(i, 10)
        x = along * 20.0 if leg % 2 == 0 else (9 - along) * 20.0
        y = leg * 25.0
        lat = LAT0 + y / 111320.0 + rng.uniform(-2e-6, 2e-6)
        lon = LON0 + x / (111320.0 * math.cos(math.radians(LAT0)))
        pts.append((lat, lon, 30.0 + rng.uniform(-1, 1)))
    return pts


def pulse(tag, t, lat, lon, alt, snr, rng, confirmed=1, freq=None,
          tail=4, fmt="%.6f"):
    freq = (148500000 + tag * 1000) if freq is None else freq
    snr_s = snr if isinstance(snr, str) else "%.6f" % snr
    fields = ["7", str(tag), str(freq), fmt % t, fmt % (t + 1.3), snr_s,
              "%.6f" % rng.uniform(0, 30), str(rng.randint(1, 50)),
              str(rng.randint(1, 3)), "%.6f" % rng.uniform(5, 40),
              "%e" % rng.uniform(1e-11, 1e-8), "1", str(confirmed),
              "%.6f" % lat, "%.6f" % lon, alt if isinstance(alt, str)
              else "%.3f" % alt]
    fields += ["%.6f" % rng.uniform(-5, 5) for _ in range(tail)]
    return ", ".join(fields)


def python_pulse(tag, t, lat, lon, alt, snr, rng, collection, slice_id,
                 yaw, confirmed=1):
    """A type-20 row, as TagTracker's _csvLogPythonPulse writes it."""
    fields = ["20", str(collection), str(slice_id), str(tag),
              str(148500000 + tag * 1000), str(rng.randint(1, 40)),
              "%.6f" % t, "%.6f" % (t + 1.5), "%.6f" % snr,
              "%.6f" % rng.uniform(1, 5), "%.7g" % rng.uniform(1e-10, 1e-8),
              "%.7g" % rng.uniform(1e-11, 1e-9), "1", str(confirmed),
              str(rng.randint(0, 3)), str(rng.randint(0, 9)),
              "%.6f" % lat, "%.6f" % lon, "%.6f" % alt,
              "%.6f" % rng.uniform(-3, 3), "%.6f" % rng.uniform(-3, 3),
              "%.6f" % yaw, "%.6f" % 0.0]
    return ", ".join(fields)


def rotation(r, n_slices=8, per_slice=3, tags=(7,), start=1767100000.0,
             collection=1):
    """Pulses of one rotation over a point near NAU: yaw steps by slice."""
    lat, lon = LAT0 + 0.0004, LON0 + 0.0006
    rows, t = [], start
    for sl in range(n_slices):
        yaw = sl * 360.0 / n_slices
        for _ in range(per_slice):
            for tag in tags:
                snr = 30 + 12 * math.cos(math.radians(yaw - 135)) + r.uniform(-2, 2)
                rows.append(python_pulse(tag, t, lat, lon, 60.0, snr, r,
                                         collection, sl, yaw,
                                         confirmed=1 if r.random() > 0.2 else 0))
                t += 1.6
    return rows


def signal(lat, lon, rng):
    """A made-up tag near the middle of the survey: stronger closer in."""
    d = math.hypot((lat - LAT0 - 0.0006) * 111320,
                   (lon - LON0 - 0.001) * 91000)
    return 45.0 - d / 8.0 + rng.uniform(-2, 2)


def body(n, rng, tags=(7, 9), start=1767000000.0, **kw):
    rows = []
    t = start
    for (lat, lon, alt) in track(n, rng):
        for tag in tags:
            rows.append(pulse(tag, t, lat, lon, alt,
                              signal(lat, lon, rng) - (tag - tags[0]), rng,
                              confirmed=1 if rng.random() > 0.15 else 0, **kw))
            t += 1.1
    return rows


def make():
    """name -> (lines, what it covers)."""
    r = random.Random(20261218)
    logs = {}

    rows = body(20, r, tail=4, fmt="%g")
    rows[5] = rows[5].replace(rows[5].split(", ")[5], "-inf", 1)
    rows[17] = rows[17].replace(rows[17].split(", ")[5], "-inf", 1)
    logs["headerless_20_collapsed_times"] = (
        [x.replace(", ", ",") for x in rows],
        "No header, 20 columns, as 2023 builds wrote: times cut to six "
        "figures (so many pulses share a time) and two -inf signal "
        "strengths.")

    rows = body(15, r, tail=5)
    rows[3] = rows[3].replace(rows[3].split(", ")[5], "-inf", 1)
    logs["position_x_21"] = (
        [H_POSITION_X] + rows,
        "'# 7 ... position_x' header, 21 columns (2024 to 2026-04), one "
        "-inf signal strength, some pulses not confirmed.")

    rows = body(15, r, tail=4)
    zero = rows[6].split(", ")
    zero[13] = zero[14] = "0.000000"
    rows[6] = ", ".join(zero)
    logs["latitude_20_with_slice_header"] = (
        [H_LATITUDE, H_SLICE] + rows,
        "The current '# 7 ... latitude' header, 20 columns, with the second "
        "'# 20' slice header line the 2026 logs carry, and one row at 0, 0, "
        "which is dropped with a warning.")

    logs["num_header_21"] = (
        [H_NUM] + body(10, r, tail=5),
        "A header line that starts 'num, tag_id' with no '#'.")

    rows = body(12, r, tail=4)
    for i in (0, 9, 18):
        lat, lon, alt = track(1, r)[0]
        rows.insert(i, "10, %.6f, %.6f, %.6f" % (lat, lon, 2000.0 + alt))
    logs["rotation_markers"] = (
        rows,
        "4-field rotation markers ('10, lat, lon, alt') among headerless "
        "pulses, which the reader drops.")

    logs["Rotation-1"] = (
        [H_LATITUDE] + body(8, r, tags=(7,), tail=4),
        "A Rotation-N.csv: the same format as a pulse log.")

    logs["position_x_34"] = (
        [H_34] + body(10, r, tail=18),
        "A '# 7 ... position_x' header with 34 columns.")

    rows = body(12, r, tail=4)
    for i in (2, 11, 20):
        f = rows[i].split(", ")
        f[2] = "0"
        f[5] = "0.000000"
        rows[i] = ", ".join(f)
    logs["heartbeat_rows"] = (
        [H_POSITION_X.replace("position_x, _y, _z, orientation_x, _y, _z, "
                              "_w, antenna_offset",
                              "position_x, _y, _z, orientation_x, _y, _z, _w")]
        + rows,
        "Heartbeat rows (frequency 0) logged like pulses, as logs from "
        "before tunnel protocol 7 are said to hold. None of the 643 real "
        "logs read on 2026-12-18 has one.")

    rows = body(10, r, tail=4)
    rows.reverse()
    f = rows[4].split(", ")
    f[15] = "nan"
    rows[4] = ", ".join(f)
    f = rows[7].split(", ")
    f[3] = "nan"
    rows[7] = ", ".join(f)
    logs["out_of_order_and_nan"] = (
        [H_LATITUDE] + rows,
        "Pulses written newest first, a missing altitude (set to 0) and a "
        "missing time (dropped), CRLF line endings.")

    logs["unrecognised_header"] = (
        [H_LATITUDE.replace("latitude", "lat_deg")] + body(6, r, tail=4),
        "Column 14 named something new: read anyway, with a warning.")

    rows = body(8, r, tail=4)
    for i, row in enumerate(rows):
        f = row.split(", ")
        f[13] = f[14] = "0.000000"
        rows[i] = ", ".join(f)
    logs["rejected_no_fix"] = (
        [H_LATITUDE, H_SLICE] + rows,
        "A bench log: every position 0, 0, so nothing is usable.")

    rows = [", ".join(x.split(", ")[:10] + x.split(", ")[11:])
            for x in body(8, r, tail=3)]
    logs["rejected_no_noise_column_19"] = (
        rows,
        "No header, 19 columns with noise_psd missing (2023, before the "
        "noise column): latitude falls in column 13 and every row is "
        "rejected. Michael, 2026-12-18: these are not supported.")

    logs["rejected_markers_only"] = (
        ["10, %.6f, %.6f, 2030.0" % (LAT0, LON0)] * 3,
        "Rotation markers only.")

    logs["rejected_header_only"] = ([H_LATITUDE], "A header and nothing else.")

    # Type-20 rows (TagTracker's rotation modes). Made after the others so
    # their random numbers do not change.
    r20 = random.Random(20261219)
    logs["python_pulse_20_rotation"] = (
        [H_LATITUDE, H_SLICE] + rotation(r20),
        "Type-20 rows only, under both header lines, as a Rotation-N.csv from "
        "the Python detector: one rotation of 8 heading slices, yaw by slice.")
    mixed = body(6, r20, tail=4, start=1767100100.0)
    rot = rotation(r20, n_slices=4, per_slice=2, tags=(7, 9),
                   start=1767100105.0, collection=2)
    merged = []
    for i in range(max(len(mixed), len(rot))):
        if i < len(rot):
            merged.append(rot[i])
        if i < len(mixed):
            merged.append(mixed[i])
    lat, lon, alt = track(1, r20)[0]
    merged.insert(3, "10, %.6f, %.6f, %.6f" % (lat, lon, 2100.0))
    merged.append("11, %.6f, %.6f, %.6f" % (lat, lon, 2100.0))
    logs["mixed_7_and_20"] = (
        [H_LATITUDE, H_SLICE] + merged,
        "Type-7 and type-20 rows mixed in one pulse log, with rotation "
        "markers: every pulse of both kinds is kept, sorted by time.")
    logs["rejected_empty"] = ([], "A zero-byte log.")
    return logs


def answer(path):
    expected = {"error": None, "warning": "", "rows": []}
    try:
        table, warning = read_pulse_table(path)
        expected["warning"] = warning
        expected["rows"] = [[repr(float(v)) for v in row]
                            for row in table.as_matrix()]
    except PulseLogError as e:
        expected["error"] = str(e)
    return expected


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--read":
        json.dump(answer(sys.argv[2]), sys.stdout)
        return
    if len(sys.argv) == 2 and sys.argv[1] == "--read-many":
        for line in sys.stdin:
            path = line.rstrip("\n")
            if path:
                sys.stdout.write(json.dumps(answer(path)) + "\n")
        return
    os.makedirs(OUT, exist_ok=True)
    for old in os.listdir(OUT):
        os.remove(os.path.join(OUT, old))
    for name, (lines, note) in make().items():
        path = os.path.join(OUT, name + ".csv")
        newline = "\r\n" if name == "out_of_order_and_nan" else "\n"
        with open(path, "w", newline="") as fh:
            fh.write("".join(l + newline for l in lines))
        expected = dict(answer(path), note=note)
        with open(os.path.join(OUT, name + ".expected.json"), "w") as fh:
            json.dump(expected, fh, indent=1)
            fh.write("\n")
        print("%-32s %4d lines  %s%s" % (
            name, len(lines),
            expected["error"] or "%d rows" % len(expected["rows"]),
            ("  warning: " + expected["warning"].replace("\n", " | "))
            if expected["warning"] else ""))


if __name__ == "__main__":
    main()
