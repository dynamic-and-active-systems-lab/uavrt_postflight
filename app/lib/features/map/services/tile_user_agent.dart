// Copied from TriTrack (github not public)
// lib/features/map/services/tile_user_agent.dart at commit 90967b6 on
// 2026-12-17; changes: the user agent and the MapTiler key's allowed agent
// name this app (edu.nau.uavrt_field_review) instead of TriTrack; one
// comment sentence updated to match.

/// The `User-Agent` every tile request this app makes must carry, and the one
/// place it is written down.
///
/// **Task 11.134 item 1. Measured before anything was designed, on
/// 2026-09-02, against a local `HttpServer` that recorded the header it was
/// actually sent.** The measurement, not a reading of the code:
///
///   * Live tiles on all six `TileLayer` sites went out as
///     `flutter_map (edu.nau.tritrack)`. Every site passed
///     `userAgentPackageName: 'edu.nau.tritrack'`, and `flutter_map` turns
///     that into a header with `putIfAbsent` — so it identified the app, but
///     it named the library first and carried no way to reach anybody.
///   * **The bulk region downloader sent `Dart/3.12 (dart:io)`.**
///     `OfflineTileDownloader` calls `client.get(url)` with no headers at
///     all, so it got the SDK's default. That is *the* library default the
///     OpenStreetMap tile usage policy says it will block, and it was on the
///     highest-volume path in the app: a region download asks for thousands
///     of tiles as fast as six concurrent requests allow, while a live map
///     asks for a screenful.
///
/// The policy (`operations.osmfoundation.org/policies/tiles/`) requires a
/// *"valid HTTP User-Agent identifying the application"* and warns that
/// generic ones are blocked. **A block arrives as tiles that stop loading**,
/// which until this task the app reported as nothing at all — see
/// [TileFetchHealth] in `tile_fetch_health.dart` for the other half.
///
/// ## Why this is a constant with no version in it
///
/// **The version is deliberately absent.** Two ways to include it and both
/// are worse than leaving it out:
///
///   * a hard-coded version string is the hand-maintained list this project
///     keeps being bitten by, and `app_info_screen.dart` already refuses one
///     for exactly this reason — it is wrong the first time somebody forgets
///     to bump it, and nothing says so;
///   * reading it from `PackageInfo` makes the header asynchronous, so a
///     tile provider built synchronously in `build()` would either wait for
///     it or send a different header on the first frame.
///
/// The policy asks for a *stable* agent that identifies the app. A version
/// makes it less stable and is only *"ideally"* included. The app's name and
/// its bundle identifier do the identifying, and the URL does the contacting.
///
/// **What the URL costs, stated rather than discovered.** It is a fact about
/// something shipped separately from the app, so an already-installed build
/// keeps sending it if the site ever moves — the same shape as the rule about
/// clients hard-coding facts about servers. It is here anyway because the
/// alternative is no contact at all, and because the durable half of the
/// string is the bundle identifier (`edu.nau.uavrt_field_review` in this
/// app): a tile operator with a question can identify
/// the app from that whether or not the address still resolves.
const String tileUserAgent =
    'UAV-RT Field Review (edu.nau.uavrt_field_review; '
    '+https://github.com/dynamic-and-active-systems-lab/uavrt_postflight)';

/// **The "Allowed User-Agent" set on the MapTiler key** (task 11.343, by
/// Michael on MapTiler's dashboard, 2026-10-31; measured then: the app's
/// agent got 200 and a generic one 403).
///
/// MapTiler matches it as an exact, case-sensitive part of the header, so
/// [tileUserAgent] must keep containing it. **Change either one and every
/// MapTiler map stops loading at once** — this is a fact about a setting
/// outside this repository, which is why it is written here beside the
/// agent and `tile_user_agent_test.dart` holds the two together. What the
/// restriction does and does not protect is in the Security Model, "The
/// MapTiler key".
const String mapTilerAllowedUserAgent = 'edu.nau.uavrt_field_review';

/// The headers every tile fetch carries — live tiles through
/// `CachedTileProvider`, and bulk downloads through `OfflineTileDownloader`.
///
/// Returns a **fresh mutable map** each call on purpose: `flutter_map`'s
/// `TileLayer` constructor calls `putIfAbsent` on `tileProvider.headers`, and
/// a shared `const` map would throw. `putIfAbsent` also means the value here
/// wins — a `TileLayer` cannot overwrite it with `flutter_map (unknown)`.
Map<String, String> tileRequestHeaders() => {'User-Agent': tileUserAgent};
