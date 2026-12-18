# uavrt_postflight

Post-flight analysis tools for the UAV-RT wildlife radio-telemetry system.

Reads a pulse log recorded during a flight, plots received signal strength across the search area, estimates a bearing to the tag, and exports a KMZ for Google Earth.

Developed under NSF awards [1556417](https://www.nsf.gov/awardsearch/show-award?AWD_ID=1556417) and [2104570](https://www.nsf.gov/awardsearch/show-award?AWD_ID=2104570).

## Where this sits

```
TagTracker (GCS)  ──writes──>  Pulse-<timestamp>.csv
                               Rotation-<N>.csv
                                     │
                                     ▼
                            uavrt_postflight
                                     │
                         plots • bearing • KMZ
```

The detection side of the system lives in [`uavrt_detection`](https://github.com/dynamic-and-active-systems-lab/uavrt_detection) and [`MavlinkTagController2`](https://github.com/DonLakeFlyer/MavlinkTagController2); the ground station is [`TagTracker`](https://github.com/DonLakeFlyer/TagTracker). This repository picks up after the aircraft lands.

## Two implementations

The same tool exists twice: the original MATLAB application and a Python port. **Both are maintained. Neither is deprecated.**

| | `matlab/` | `python/` |
|---|---|---|
| Run it | `clear classes; pulseplotter2` | `python pulseplotter.py` |
| Needs | MATLAB (base install, no toolboxes) | Python 3.8+, numpy, matplotlib |
| Licence cost | MATLAB licence required | none |
| GUI | App Designer / `uifigure` | tkinter + matplotlib |
| Automated tests | `check_layout.py` (layout declarations only) | `test_core.py`, `test_gui.py`, `test_layout.py` |
| Also contains | `MONOPOLE_SCAN_MAPPING.m`, an antenna-pattern analysis script | — |

**Which to use.** If you have MATLAB and are already working in it, `matlab/` is the original and the one the PI uses. If you do not have a MATLAB licence — which is most field collaborators, and most people who find this repository — `python/` gives you the whole tool for free.

**Why both exist.** The MATLAB version was written first and carries the project's history. The Python port removes the licence as a barrier to adoption, which matters for an open-source instrument intended for wildlife biologists rather than engineering labs. Keeping both is a deliberate cost: a change to the analysis has to be made twice, or it diverges.

**They are meant to agree.** Same inputs, same outputs, same numbers. If you find a case where they disagree, that is a bug in one of them — please report it with the pulse log that shows it.

### Feature parity

Verified by source comparison on 2026-09-02. The Python port implements every control and feature of `pulseplotter2.m`:

- Load any TagTracker pulse log, all four header variants, rotation records rejected
- Tag selection; axis modes `x, y` and `Lon, Lat`; properties `SNR`, `STFT Score`, `Time`, `Altitude (m)`
- Value and Divergence plot modes
- Grid resolution and smoothing window
- Time-range and SNR-range filters, with the time range opening on the flight proper:
  takeoff and landing are deselected on load, but stay within the slider's limits
- Takeoff elevation
- Optional known-tag marker at a given latitude/longitude
- Three saved bearing slots plus Off, with save and clear
- Gradient bearing estimate reporting bearing, confidence and spread
- KMZ export: styles declared once and referenced by `styleUrl`, marker icon packaged inside the archive, interpolated surface as a GroundOverlay raster, contour lines in a separate folder switched off by default

Both windows use the same arrangement: a fixed-width control column on the left,
divided into **Data selection**, **Surface**, **Tag position** and **Bearing**,
and the plot with its two range sliders on the right. Both columns scroll rather
than hiding controls when the window is too short, and both resize without any
control being clipped or drawn over another.

Differences, none of them functional gaps in the port:

- `MONOPOLE_SCAN_MAPPING.m` is MATLAB-only. It is a standalone antenna-pattern analysis script, not part of the plotter.
- `matlab/` ships the app twice — `pulseplotter2.m` and `pulseplotter.mlapp` — which is a MATLAB packaging quirk, not a second implementation. As of the 2026-09-02 layout rework the two are no longer identical: `pulseplotter2.m` builds its window from nested `uigridlayout` containers, the `.mlapp` still carries App Designer's absolute `Position` vectors. `pulseplotter2.m` is the one to run. See `CLAUDE.md`.
- The Python version has automated tests; the MATLAB version has only
  `check_layout.py`, which checks the window's grid declarations and nothing else.
- Neither has been checked numerically against the other on a shared pulse log. The port was verified by reading both sources, and the Python tests assert MATLAB semantics for things like `movmean`, but no side-by-side run on real data has been done. That is the obvious next step, and until it is done "same numbers" is an intention rather than a measurement.

## Requirements

MATLAB, base install only — **no toolboxes**. That is deliberate: the app runs on a bare MATLAB, and the numeric core is plain arithmetic and string building so it ports cleanly to other platforms.

Previously required and now removed: Automated Driving Toolbox (`latlon2local`/`local2latlon`), Mapping Toolbox (`wrapTo360`), Statistics Toolbox (`nanmean`), and a third-party KML toolbox.

## Quick start

```matlab
cd matlab
clear classes        % MATLAB caches classdefs - do not skip after an edit
pulseplotter2
```

or, with no MATLAB licence:

```bash
cd python
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
python pulseplotter.py
```

**Load Data** → choose a `Pulse-*.csv` → **Export KML** writes a `.kmz`.

## Documentation

The user guide, `DOCS/pulseplotter-guide.tex`, is the place to start: an overview covering
installation for both implementations, a worked example, a control reference, and the mathematics
of the bearing estimator with its failure modes.

**No real animal or tag data is kept in this repository** (since 2026-12-18). The guide's figures
come from real flights, so the built guide (`pulseplotter-guide.pdf`), its figures, the field-review
prototype report (`fieldreview-prototype.pdf`, with its validation figures and tables) and the
app's own screenshots are not here. They are in the private repository `dynamic-and-active-systems-lab/uavrt_postflight_old`, which also holds this
repository's history before 2026-12-18. To rebuild the guide from your own copy of the logs, run
`make -C DOCS all`; the figures it writes to `DOCS/figures/` are ignored by git. The known tag
positions the validation checks against are read from a private file outside the repository
(`python/known_positions.py`).

## Contents

```
DOCS/      user guide source and the scripts that draw its figures
app/       the field review app (Flutter): Android, iOS and macOS
matlab/    the original MATLAB application
python/    the Python port
```

### `matlab/`

| File | Purpose |
|---|---|
| `pulseplotter2.m` | The application. Run this one. |
| `pulseplotter.mlapp` | App Designer package. Same analysis code, **older layout** - see the note below. |
| `readpulsetable.m` | Reads any TagTracker pulse-log variant into a stable table. |
| `kmzwrite.m` | Writes the KMZ. |
| `geo2enu.m` / `enu2geo.m` | Geodetic ↔ local ENU conversion. |
| `MONOPOLE_SCAN_MAPPING.m` | Standalone antenna-pattern analysis script sharing the same helpers. |
| `check_layout.py` | Checks the app's grid layout declarations without needing MATLAB. |

The four helper functions must sit alongside the app — it calls them by name. Moving the `.mlapp` on its own, or packaging it as a MATLAB App, breaks it unless the helpers come too.

### `python/`

| File | Purpose |
|---|---|
| `pulseplotter.py` | The application. Run this one. |
| `readpulsetable.py` | Pulse-log reader, same four variants. |
| `kmzwrite.py` | KMZ writer. |
| `geodesy.py` | Geodetic ↔ local ENU conversion. |
| `analysis.py` | Gridding, smoothing, gradient bearing, divergence. |
| `test_core.py` / `test_gui.py` | Automated tests. |
| `test_layout.py` | Layout audit: nothing clipped or overlapping at any window size. |

See `python/README.md` for install and virtual-environment guidance.

## Pulse log formats

TagTracker has shipped four header variants of the same file, including one 2023 build with no header at all. In every variant the first 16 fields of a pulse record appear in the same order, with columns 14/15/16 being latitude, longitude and altitude, so `readpulsetable` parses **positionally** and ignores the header names.

It also handles two things `readtable` gets wrong: the leading `#` on the header line, and the 4-field rotation start/stop records interleaved among the pulse records — which `readtable` turns into bogus "pulses" carrying a latitude in the `tag_id` column.

Output is a table sorted by `start_time_seconds` with stable column names regardless of source build.

## Bearing estimate

The gradient of the interpolated SNR surface points toward the tag. The estimator takes the magnitude-weighted circular mean of gradient directions, excluding cells outside the convex hull. The magnitude weight cancels the unit-vector normalisation, so the reported **direction** is the plain vector sum of the gradient field — the same as a component average. What the circular form adds is the **confidence**, the length of the summed vector over the sum of the lengths, which a component average has no counterpart for. It reports three numbers, all shown in the plot title:

- **bearing** — compass degrees, 0 = north, clockwise
- **confidence** — resultant length, 0 to 1; 1 means every cell agrees
- **spread** — circular standard deviation

> **Not yet validated against ground truth.** The estimator is verified numerically — exact on clean linear fields, 45.00° on a point-source field whose true bearing is 45°, with confidence collapsing as noise rises — but it has not been checked against a flight with a known tag position. Treat bearings as indicative until that is done.

## KMZ output

Styles are declared once and referenced by `styleUrl`, and the marker icon is packaged inside the archive, so exports render **with no network connection** — which matters in the field. The interpolated surface ships as a GroundOverlay raster with transparent NaN cells; contour lines are included in a separate folder, switched off by default.

For reference, the previous third-party-toolbox output inlined a full `<Style>` block into every placemark and pointed each icon at `maps.google.com`: 894 bytes per pulse against 311 now, and 582 KB against 162 KB on a representative export.

## Geodesy

A flat-earth approximation using WGS84 meridional and normal radii at the reference latitude — the same approach as `latlon2local`, with the same argument order, so it is a drop-in replacement. Agreement with a rigorous ECEF-based ENU transform is under 5 cm over a 1 km box, checked from −37° to +54° latitude.

Because the transform is linear in x and y independently, a rectangular ENU grid maps to an exactly rectangular latitude/longitude box, which is what makes the KML GroundOverlay exact rather than approximate.

## Notes for contributors

`CLAUDE.md` in this directory carries the working notes: editing hazards (App Designer silently reverts external edits to `.mlapp` files), MATLAB path collisions with sibling repositories, verification practice, and open items. Read it before making changes.

## License

GPL-3.0. See [LICENSE](LICENSE).
