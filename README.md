# uavrt_postflight

Post-flight review for the UAV-RT wildlife radio-telemetry system. After the tracking drone lands,
these tools read the logs the ground station wrote. They map where the tag's signal was strongest,
draw the drone's on-board bearings to the tag, and estimate where the tag is.

The main tool is the **UAV-RT Field Review app**, written in Flutter for Android, macOS and iOS. It
is meant to be used in the field, on the ground-station controller or a laptop, minutes after a
flight. The repository also keeps the original MATLAB plotter and its Python port. The Python port
is the reference the app's numbers are checked against.

The tools are for the people who fly UAV-RT searches: wildlife biologists, field technicians and
the lab that builds the system. They were developed under NSF awards
[1556417](https://www.nsf.gov/awardsearch/show-award?AWD_ID=1556417) and
[2104570](https://www.nsf.gov/awardsearch/show-award?AWD_ID=2104570).

Every screenshot here comes from simulated or made-up flights near Northern Arizona University in
Flagstaff, not from a real animal.

## Screenshots

**A survey flight.** Each dot is a received pulse, colored by signal strength. The shaded surface
is the signal map, interpolated between pulses. The red marker is where the signal was strongest.
The legend gives the color scale and says where the flight path came from.

![Survey flight: pulses colored by signal strength, the signal map and the strongest-signal marker](DOCS/images/survey-signal-map.png)

**Bearings from rotations.** The drone spins in place to take a bearing. Each bearing is drawn as
a cyan line with a shaded wedge, and a rose at its start shows signal strength by heading. Where
two or more bearings cross, the app estimates the tag position. Here two bearings from a simulated
session put the estimate 2 m from the simulated transmitter.

![Two ticked bearings, their pulse roses and the position estimate](DOCS/images/bearings-ticked.png)

**The Flights list.** Each TagTracker session folder lists its pulse logs and its rotation files.
Tapping a file opens it on the map. The tick box beside a rotation adds its bearing to the
estimate, and ticks can come from different sessions.

![The Flights list with one session folder and two ticked rotations](DOCS/images/flights-list.png)

**One rotation's plot.** Tapping a rose opens that rotation's signal strength at each heading,
with the bearing the drone reported.

![A rotation's polar plot of signal strength by heading](DOCS/images/rotation-plot.png)

## What the app does

- **Signal map for survey flights.** It interpolates signal strength between pulses and marks the
  strongest-signal position and any other peaks, numbered by strength. The strongest-signal
  position is where the signal peaked, not where the tag is.
- **Selection by time and altitude.** Sliders in a panel at the bottom of the map choose which
  pulses count. "Cruise only" keeps the working-height part of the flight and drops the climb and
  descent. A signal-strength floor hides weak areas without moving the peak.
- **Color by property.** Pulses can be colored by signal strength, detection score, time or
  altitude.
- **On-board bearings.** Bearings come from the `BEARING_RESULT` messages in the telemetry log, one
  for each rotation. You choose which to combine by ticking rotation files in Flights, across
  sessions if needed. With nothing ticked, the map shows the open session's bearings.
- **Position estimate.** It uses the pairwise intersections and Lenth's maximum-likelihood
  estimate. With three or more bearings it also draws a 95% error ellipse.
- **Surface-slope bearing (experimental).** A bearing taken from the slope of the signal map.
  It is unreliable where nearby terrain shapes the signal, and it is not an on-board bearing.
- **Known tag position.** For tests, you can record where a tag really was and compare it with
  the strongest signal and the estimate. A long press on the map shows that point's position with
  Copy. Saving it as a known tag position is a separate, deliberate step, and the latitude and
  longitude can be typed in. The marker has Edit and Delete.
- **Offline maps.** You can save map areas with satellite or terrain imagery and elevation data for
  use without a network.
- **Export.** It exports a KMZ for Google Earth (pulses, signal map and contours) and shares a map
  point as GPX or coordinates.
- **Local metres view.** It can show positions as x east and y north in metres from takeoff,
  instead of on a basemap.
- **Following the log folder.** The app can watch TagTracker's log folder and copy new flights in
  as they arrive. This is used on Android and macOS; on iOS it is built but untested.

## What it reads

The app reads the files TagTracker, the ground-station software, writes on the controller:

- `Pulse-<time>.csv`: the pulses heard during a connection, with positions. Every TagTracker
  header variant since 2023 is read, including the headerless one.
- `Rotation-<N>.csv`: the pulses from one rotation.
- `Pulse-<time>.json`: a sidecar naming the telemetry log for that pulse log.
- `*.tlog`: the MAVLink telemetry log. It gives the flight path and the on-board bearings.

TagTracker keeps a session's files together in one `TagTracker-Session-<time>/` folder. You can open
a whole session folder, or single files from anywhere. The app does not read the logs written on
the drone's own computer.

## Platforms and installing

| Platform | Status |
|---|---|
| Android | Built and run on the SIYI UniRC 7 Pro controller. Release APKs are signed with the project's own key; the copy on the controller so far is a debug build. |
| macOS | Built and used. There is no packaged release yet; build it from source. |
| iOS | Builds, but has not yet been installed or tested on a device. |

To install on Android, copy the APK to the device and open it. An APK signed with the release key
cannot replace one signed with a debug key, so uninstall a debug build first.

## Building from source

You need Flutter 3.47 or later (Dart 3.13), and for each platform its usual toolchain: Android
Studio's SDK, or Xcode.

```bash
cd app
flutter pub get
flutter test
flutter build apk --release \
  --dart-define-from-file=<path>/esri_key.json \
  --dart-define-from-file=<path>/maptiler_key.json
flutter build macos --release \
  --dart-define-from-file=<path>/esri_key.json \
  --dart-define-from-file=<path>/maptiler_key.json
```

**Map keys.** The basemaps need an Esri key and a MapTiler key. Each key file is a small JSON file
of the form `{"ESRI_KEY": "…"}` or `{"MAPTILER_KEY": "…"}`, passed with `--dart-define-from-file`.
Keep the key files outside the repository and never commit them. Without the keys, the app still
builds and reads logs, but the basemaps do not load.

**Android signing.** `android/app/build.gradle.kts` reads a key-properties file. It finds it at the
path in `UAVRT_FIELD_REVIEW_KEY_PROPERTIES` (an environment variable or Gradle property), or in the
lab's private folder beside this repository. Without one, a release build is signed with the debug
key and Gradle prints a warning. Keep a backup of the keystore: without it, no later build can
update an installed copy.

The integration tests in `app/integration_test/` run on a Mac with `flutter test integration_test
-d macos` and save screenshots. They use their own flight library, not the user's.

## Repository layout

```
app/       the field review app (Flutter): lib/, unit and widget tests in test/,
           on-device tests in integration_test/, fixture generators in tool/
python/    the Python port and the reference for the app's analysis
matlab/    the original MATLAB plotter
DOCS/      the user guide source, its figure scripts, and these screenshots (DOCS/images/)
```

## Data policy

No real animal or tag data is kept in this repository. That covers logs, positions and
screenshots. Test fixtures are simulated or made up, placed near Northern Arizona University in
Flagstaff, and generated by the scripts in `app/tool/`. Real flights stay with the lab. The known
tag positions used to validate the analysis are read from a private file outside the repository
(`python/known_positions.py`). The repository's history before 2026-12-18, the built user guide and
the field-review prototype report show real flights and are kept in a private repository.

## The Python reference and parity tests

The app's analysis is a Dart port of `python/analysis.py` and `python/fieldreview.py`:

- selection
- smoothing
- grid spacing
- triangulation
- peaks and lobes
- the signal floor
- the gradient bearing
- contours
- the KMZ writer

The scripts in `app/tool/` run the Python on made-up logs and save its results as JSON fixtures, and
the Dart tests check the app against them. A change to the analysis goes into the Python first,
then the fixtures are regenerated and the Dart is changed to match.

Pulses logged at exactly the same position are merged into one point at their mean signal strength
before the surface is built, in both versions.

## The MATLAB and Python plotters

Before the app, post-flight review was a desktop plotter: `matlab/pulseplotter2.m`, and its Python
port `python/pulseplotter.py`. Both load one pulse log and plot signal strength. They estimate a
gradient bearing and export a KMZ.

```matlab
cd matlab
clear classes        % MATLAB caches classdefs; do not skip after an edit
pulseplotter2
```

```bash
cd python
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
python pulseplotter.py
```

The MATLAB version needs only a base MATLAB install, with no toolboxes. The Python version needs
Python 3.8 or later, numpy and matplotlib. `python/README.md` covers the Python install. The user
guide source is `DOCS/pulseplotter-guide.tex`. `make -C DOCS all` builds it from your own copy of the
logs.

### Pulse log formats

TagTracker has shipped four header variants of the pulse log, one of them with no header at all. In
every variant the first 16 fields of a pulse record come in the same order, with columns 14, 15 and
16 holding latitude, longitude and altitude. So every reader here (`readpulsetable.m`,
`readpulsetable.py`, and the app's `pulse_log_reader.dart`) parses by position and ignores the
header names. The readers also skip the 4-field rotation start and stop records that the full pulse
log mixes in among the pulses.

### Gradient bearing

The gradient of the interpolated signal surface points toward stronger signal. The estimator takes
the magnitude-weighted circular mean of the gradient directions inside the flown area. It reports:

- the bearing, in compass degrees
- a confidence from 0 to 1, where 1 means every cell agrees
- a spread, the circular standard deviation

It is exact on synthetic fields. It is known to fail where terrain near the drone shapes the
signal, so treat it as experimental. The app labels it that way.

### KMZ output

Styles are declared once and the marker icon is packed inside the archive, so an export opens with
no network connection. The signal surface is a GroundOverlay image, and contour lines are in a
separate folder that is off by default.

### Geodesy

Local positions use a flat-earth approximation with the WGS84 radii at the reference latitude. It
agrees with a rigorous ECEF transform to under 5 cm over a 1 km box, checked from −37° to +54°
latitude.

## For contributors

Read `CLAUDE.md` before making changes. It carries the editing hazards (App Designer overwrites
external edits to `.mlapp` files, MATLAB caches classes) and the working notes. Any change to what
the app does, how it is built or installed, or what it reads must update this README in the same
commit, as `CLAUDE.md` describes.

## License

GPL-3.0. See [LICENSE](LICENSE).
