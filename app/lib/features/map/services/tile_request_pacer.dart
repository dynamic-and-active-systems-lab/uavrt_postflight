// Copied from TriTrack (github not public)
// lib/features/map/services/tile_request_pacer.dart at commit 90967b6 on
// 2026-12-17; changes: none.

import 'dart:async';
import 'dart:io' show HttpDate, HttpException;
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

/// **One speed limit for every map download on this device** (task 11.346).
///
/// MapTiler's limit is **20,000 tiles per 15 minutes per IP address** (about
/// 1,330 a minute), and they asked us to stay around 800–1,000 a minute per
/// device and to back off on HTTP 429 (Emma Haggerty, MapTiler, 2026-11-02).
/// [mapTiler] holds every download to **900 a minute**, however many layers
/// and areas are downloading at once. The limit is per IP address, so a crew
/// sharing one camp Wi-Fi or satellite link shares it; two phones on one link
/// can still reach 1,800 a minute between them, and the 429 handling below is
/// what keeps that case working.
///
/// **Why it is needed and not only polite, measured 2026-11-02 on the Mac:**
/// a tile MapTiler has drawn before comes back in about 50 ms, and the old
/// downloader (six at a time, no limit) then ran at **4,267 tiles a minute**.
/// A tile nobody has asked for before takes about a second, which is what
/// made the old downloader slow: 235 a minute on the same Mac.
///
/// **How:** requests are spaced evenly — one every 1/900 of a minute (66.7
/// ms) — rather than allowed in bursts, so no sixty seconds can ever hold
/// more than 900 of them, and a download that has been waiting never makes
/// up for it with a rush. Elevation tiles come from AWS, not MapTiler, and do
/// not pass through here.
///
/// **When MapTiler says slow down (429)**, [slowDown] stops every download on
/// the device: for as long as the response's `Retry-After` asks, or, when it
/// does not say, for an exponentially growing wait with random jitter (so
/// several phones on one link do not all come back at the same instant).
/// [waitingUntil] is what the download card reads to say so.
class TileRequestPacer {
  TileRequestPacer({required int perMinute, math.Random? random})
      // Rounded up: 60 s / 900 is 66,666.7 µs, and rounding it down let a
      // minute hold 901 (the shared-limit test found it).
      : interval = Duration(microseconds: (60000000 + perMinute - 1) ~/ perMinute),
        _random = random ?? math.Random();

  /// MapTiler map tiles a minute, at most, from this device.
  static const mapTilerPerMinute = 900;

  /// The one every MapTiler download shares.
  static final TileRequestPacer mapTiler =
      TileRequestPacer(perMinute: mapTilerPerMinute);

  /// The time between two requests' starts.
  final Duration interval;
  final math.Random _random;

  DateTime? _next;
  int _slowDowns = 0;

  /// Set while every download is waiting because MapTiler answered 429;
  /// null otherwise.
  final ValueNotifier<DateTime?> waitingUntil = ValueNotifier(null);

  /// The first wait after a 429 that names no time, and the longest any
  /// such wait grows to.
  static const backoffStart = Duration(seconds: 5);
  static const backoffMax = Duration(minutes: 2);

  /// The longest `Retry-After` honored as given. MapTiler counts over
  /// fifteen minutes, so nothing it asks for should be longer.
  static const retryAfterMax = Duration(minutes: 15);

  /// Waits until this device may send one more request, and claims that
  /// slot. Returns false, without claiming anything, if [isCancelled] turns
  /// true while waiting (it is asked at least once a second).
  Future<bool> acquire({bool Function()? isCancelled}) async {
    while (true) {
      if (isCancelled?.call() ?? false) return false;
      final now = clock.now();
      final paused = waitingUntil.value;
      if (paused != null) {
        if (now.isBefore(paused)) {
          await _sleep(paused.difference(now));
          continue;
        }
        waitingUntil.value = null;
      }
      final next = _next;
      final slot = next == null || next.isBefore(now) ? now : next;
      if (slot.isAfter(now)) {
        // Wait without claiming, then look again: a 429 may have arrived
        // meanwhile, and another download may have taken this slot.
        await _sleep(slot.difference(now));
        continue;
      }
      _next = slot.add(interval);
      return true;
    }
  }

  /// At most a second at a time, so a cancel is noticed.
  static Future<void> _sleep(Duration d) => Future<void>.delayed(
        d > const Duration(seconds: 1) ? const Duration(seconds: 1) : d,
      );

  /// A request came back with something other than 429. **Not counted
  /// while a wait is on**: an answer that lands then was asked for before
  /// the 429, and says nothing about whether MapTiler has recovered.
  void succeeded() {
    if (!_waiting(clock.now())) _slowDowns = 0;
  }

  bool _waiting(DateTime now) {
    final until = waitingUntil.value;
    return until != null && until.isAfter(now);
  }

  /// MapTiler answered 429. Every download on the device waits for the
  /// returned duration: [retryAfter] if MapTiler gave one, otherwise an
  /// exponential backoff with jitter. A wait already longer is kept.
  Duration slowDown({Duration? retryAfter}) {
    final now = clock.now();
    // Up to [OfflineTileDownloader.maxInFlight] requests per download are
    // already out when the first 429 arrives, and each may be refused too.
    // That is one refusal: without this, sixteen of them doubled the wait
    // sixteen times, to its two-minute ceiling (a test found it).
    if (retryAfter == null && _waiting(now)) {
      return waitingUntil.value!.difference(now);
    }
    _slowDowns++;
    final Duration wait;
    if (retryAfter != null) {
      wait = retryAfter > retryAfterMax ? retryAfterMax : retryAfter;
    } else {
      final doubled = backoffStart * math.pow(2, _slowDowns - 1).toInt();
      final cap = doubled > backoffMax ? backoffMax : doubled;
      // Half fixed, half random: never shorter than half the backoff, and
      // two phones that were refused together come back apart.
      wait = cap ~/ 2 + cap * (_random.nextDouble() / 2);
    }
    final until = now.add(wait);
    final current = waitingUntil.value;
    if (current == null || until.isAfter(current)) waitingUntil.value = until;
    return wait;
  }

  /// Forgets any wait and spacing — for tests, which share [mapTiler].
  @visibleForTesting
  void reset() {
    _next = null;
    _slowDowns = 0;
    waitingUntil.value = null;
  }

  /// Reads an HTTP `Retry-After` header: either a number of seconds or an
  /// HTTP date. Null when absent or unreadable.
  static Duration? parseRetryAfter(String? header, {DateTime? now}) {
    if (header == null) return null;
    final text = header.trim();
    final seconds = int.tryParse(text);
    if (seconds != null) return seconds < 0 ? null : Duration(seconds: seconds);
    try {
      final at = HttpDate.parse(text);
      final wait = at.difference(now ?? clock.now());
      return wait.isNegative ? Duration.zero : wait;
    } on FormatException {
      return null;
    } on HttpException {
      // `HttpDate.parse` throws this for some malformed dates.
      return null;
    }
  }
}
