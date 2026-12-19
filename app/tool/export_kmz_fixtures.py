#!/usr/bin/env python3
"""Expected Google Earth exports for the app, from python/kmzwrite.py.

For made-up logs in app/test/fixtures/surface/ (near NAU, Flagstaff), runs
the frozen Python field review and kmzwrite() on what the app exports:
the surface with the signal floor applied, the selected pulses with a
finite signal strength (colored by it), and the strongest signal and lobes
as markers. Writes app/test/fixtures/kmz/<case>.expected.json holding the
KML text and the two pictures' pixels, for test/analysis/kmz_python_test.dart.

Also writes app/lib/features/analysis/turbo.dart, matplotlib's turbo table,
which the app's export colors with.

    python3 app/tool/export_kmz_fixtures.py
"""

import base64
import io
import json
import os
import sys
import tempfile
import zipfile

import numpy as np
from PIL import Image

APP = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(APP), "python"))

import analysis  # noqa: E402
import fieldreview  # noqa: E402
from kmzwrite import kmzwrite  # noqa: E402
from matplotlib import colormaps  # noqa: E402
from readpulsetable import read_pulse_table  # noqa: E402

SURFACE = os.path.join(APP, "test", "fixtures", "surface")
OUT = os.path.join(APP, "test", "fixtures", "kmz")

CASES = [
    # name, log, tag, floor dB (None: no floor)
    ("one_lobe_floor10", "one_lobe.csv", 42, 10.0),
    ("two_lobes_floor30", "two_lobes.csv", 3, 30.0),
    ("on_edge_no_floor", "on_edge.csv", 5, None),
]

# With terrain at takeoff: python/pulseplotter.py's alt_abs = alt_rel +
# elevation, written absolute. 2100.5 m is made up (Flagstaff is ~2100 m).
TAKEOFF_CASE = ("one_lobe_takeoff_2100_5", "one_lobe.csv", 42, 10.0, 2100.5)


def write_turbo():
    lut = colormaps["turbo"](np.arange(256))[:, :3]
    lines = ['// matplotlib\'s "turbo" colormap, 256 entries (Google, Apache-2.0;',
             '// matplotlib/_cm_listed.py _turbo_data), written by',
             '// tool/export_kmz_fixtures.py so the Google Earth export colors',
             '// match python/kmzwrite.py exactly. Do not edit by hand.',
             'const List<List<double>> turboLut = [']
    lines += ['  [%r, %r, %r],' % (float(r), float(g), float(b)) for r, g, b in lut]
    lines.append('];')
    path = os.path.join(APP, "lib", "features", "analysis", "turbo.dart")
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")


def pixels(png):
    im = Image.open(io.BytesIO(png)).convert("RGBA")
    return {"w": im.width, "h": im.height,
            "rgba": base64.b64encode(im.tobytes()).decode()}


def main():
    write_turbo()
    os.makedirs(OUT, exist_ok=True)
    for name, log, tag, floor, elev in [c + (None,) for c in CASES] + [TAKEOFF_CASE]:
        table, _ = read_pulse_table(os.path.join(SURFACE, log))
        r = fieldreview.review(table, tag_id=tag, trim=False, floor_db=floor)
        a = r["arrays"]
        grid = analysis.apply_floor(a["grid"], a["floor_mask"])
        snr = a["sel_snr"]
        ok = np.isfinite(snr)
        names = ["Strongest signal (not the tag position)"] + [
            "Lobe %d" % (p["rank"] + 1) for p in r["peaks"][1:]]
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "out.kmz")
            kmzwrite(path, grid_lat=a["grid_lat"], grid_lon=a["grid_lon"], grid_value=grid,
                     point_lat=a["sel_geo"][ok, 0], point_lon=a["sel_geo"][ok, 1],
                     point_value=snr[ok],
                     **({} if elev is None else dict(
                         point_alt=a["sel_alt"][ok] + elev,
                         point_altitude_mode="absolute")),
                     marker_lat=[p["lat"] for p in r["peaks"]],
                     marker_lon=[p["lon"] for p in r["peaks"]],
                     marker_name=names, marker_folder_name="Signal peaks",
                     point_folder_name="Pulses (tag %d)" % tag,
                     name=os.path.splitext(log)[0],
                     description="Tag %d, signal strength; %s" % (tag,
                         "no saved terrain at takeoff, so the pulses are on the ground"
                         if elev is None else
                         "altitudes are %.1f m (terrain at takeoff) + height above launch"
                         % elev),
                     value_name="SNR (dB)")
            with zipfile.ZipFile(path) as z:
                out = {"log": log, "tag": tag, "floor_db": floor, "takeoff_m": elev,
                       "kml": z.read("doc.kml").decode(),
                       "surface": pixels(z.read("files/surface.png")),
                       "dot": pixels(z.read("files/dot.png")),
                       "names": sorted(z.namelist())}
        with open(os.path.join(OUT, name + ".expected.json"), "w") as f:
            json.dump(out, f)
        n_contour = out["kml"].count("<LineString>")
        print("%-20s %d bytes of KML, %d contour lines, surface %dx%d" % (
            name, len(out["kml"]), n_contour, out["surface"]["w"], out["surface"]["h"]))


if __name__ == "__main__":
    main()
