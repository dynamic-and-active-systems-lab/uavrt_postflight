// Copied from TriTrack (github not public)
// lib/features/map/services/maptiler_key.dart at commit 90967b6 on
// 2026-12-17; changes: none (the file paths in the comment below are
// TriTrack's; this app is built with
// --dart-define-from-file=/Users/mws22/Developer/uavrt/PRIVATE/keys/maptiler_key-uavrt_postflight.json,
// and its key's Allowed User-Agent is edu.nau.uavrt_field_review).

/// The MapTiler API key, **read at build time and never written in this
/// repository** (task 11.343 on the trial branch; brought to `main` by task
/// 11.341).
///
/// It comes from a git-ignored file passed to the build:
///
/// ```
/// flutter run --dart-define-from-file=CLAUDE_DOCS/maptiler_info/maptiler_key.json
/// ```
///
/// where that file holds one line, `{"MAPTILER_KEY": "<the key>"}`. The
/// folder is git-ignored, so a broad `git add` cannot pick the file up.
///
/// **A build without the file has a key of `''`**, which is what every test,
/// the nightly and the VM are: they never pass the file. Such a build still
/// builds and runs. Its map sources refuse to make a request
/// ([TileSource.isConfigured] in `tile_sources.dart`), so nothing automated
/// can spend a MapTiler request, and the maps say they are not set up
/// instead of drawing nothing in silence.
/// `test/security/no_committed_secrets_test.dart` fails if the file's value
/// ever appears in a tracked file or anywhere in the history.
///
/// **The key is not secret from somebody holding the app** — it travels in
/// every tile URL and can be read out of the build — so the protection that
/// matters is MapTiler's "Allowed User-Agent" restriction, set on the key to
/// `edu.nau.tritrack`, a part of [tileUserAgent]. What that does and does not
/// protect, and how the key is replaced, is in the Security Model
/// (`CLAUDE_DOCS/SECURITY_MODEL.md`, "The MapTiler key").
library;

/// The key, or the empty string in a build that was not given one.
const String mapTilerKey = String.fromEnvironment('MAPTILER_KEY');

/// Whether this build carries a MapTiler key.
const bool hasMapTilerKey = mapTilerKey != '';
