// Copied from TriTrack (github not public)
// lib/features/map/services/esri_key.dart at commit 90967b6 on 2026-12-17;
// changes: none (the file paths in the comment below are TriTrack's; this
// app is built with
// --dart-define-from-file=/Users/mws22/Developer/uavrt/PRIVATE/keys/esri_key-uavrt_postflight.json).

/// The Esri API key, **read at build time and never written in this
/// repository** (task 11.349), the same way as the MapTiler key
/// (`maptiler_key.dart`).
///
/// It comes from a git-ignored file passed to the build beside MapTiler's:
///
/// ```
/// flutter run \
///   --dart-define-from-file=CLAUDE_DOCS/maptiler_info/maptiler_key.json \
///   --dart-define-from-file=CLAUDE_DOCS/esri_info/esri_key.json
/// ```
///
/// where the Esri file holds one line, `{"ESRI_KEY": "<the key>"}`. The
/// folder is git-ignored, so a broad `git add` cannot pick the file up, and
/// `test/security/no_committed_secrets_test.dart` fails if the file's value
/// ever appears in a tracked file or anywhere in the history.
///
/// **What the key is for: viewing Esri's maps online, nothing else.** It is
/// made on ArcGIS Location Platform with the basemap privileges only. Esri's
/// free tier is 2 million basemap tiles a month; with no payment method on
/// the account, Esri stops serving tiles for the rest of the month rather
/// than billing. **Esri's API keys last at most a year**, so the key has a
/// renewal date, and a build carrying an expired key draws no Esri map (the
/// map then says new tiles are not arriving).
///
/// **A build without the file has a key of `''`**, which is what every test,
/// the nightly and the VM are. Such a build still draws the USGS maps inside
/// the United States and the saved MapTiler maps everywhere, and it says what
/// is missing instead of drawing nothing in silence: an Esri source in such a
/// build is not configured ([TileSource.isConfigured]) and asks nobody.
///
/// **The key travels in every Esri tile URL** (`token=`, the form Esri's
/// "Map tile services" list documents), so a tile URL must never be printed
/// into a report or a log that is kept.
library;

/// The key, or the empty string in a build that was not given one.
const String esriKey = String.fromEnvironment('ESRI_KEY');

/// Whether this build carries an Esri key.
const bool hasEsriKey = esriKey != '';
