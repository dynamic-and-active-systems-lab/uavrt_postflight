// Copied from TriTrack (github not public)
// lib/features/map/services/tile_request_tally.dart at commit 90967b6 on
// 2026-12-17; changes: none.

/// **How many map requests this run of the app has made, by who it asked**
/// (task 11.345).
///
/// MapTiler bills by request, and Esri's free month is a number of tiles, so a
/// run that costs more than expected should be seen when it happens and not
/// when a dashboard catches up days later. Every request the app makes for a
/// map tile — a streamed tile (`StreamedTileProvider`) or a downloaded one
/// (`OfflineTileDownloader`) — is counted here, at the moment it is sent,
/// whether or not an answer came back: a refused request costs the same as a
/// served one on the provider's side.
///
/// **It keeps a host name and a number, never a URL.** An Esri tile's URL
/// carries the key (`token=`), and a count that remembered its URLs would be a
/// log that holds the key. The screenshot harness prints this at the end of a
/// run (`integration_test/screenshots/capture_test.dart`), which is why that
/// matters.
class TileRequestTally {
  TileRequestTally._();

  static final TileRequestTally instance = TileRequestTally._();

  final Map<String, int> _byHost = {};

  /// Counts one request to [url]'s host. Only the host is kept.
  void recordRequestTo(String url) {
    final host = Uri.tryParse(url)?.host ?? '';
    final name = host.isEmpty ? 'unknown' : host;
    _byHost[name] = (_byHost[name] ?? 0) + 1;
  }

  /// Requests made to [host] so far this run.
  int requestsTo(String host) => _byHost[host] ?? 0;

  /// Every host asked, with its count, sorted by host.
  Map<String, int> get byHost => Map.unmodifiable(
        Map.fromEntries(_byHost.entries.toList()
          ..sort((a, b) => a.key.compareTo(b.key))),
      );

  int get total => _byHost.values.fold(0, (a, b) => a + b);

  /// **For tests, and for a run that wants a fresh count.**
  void reset() => _byHost.clear();
}
