// Copied from TriTrack (github not public)
// lib/features/map/services/esri_service_credit.dart at commit 90967b6 on
// 2026-12-17; changes: none.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/net/request_deadline.dart';
import 'tile_sources.dart';

/// **The data names Esri's own service gives for its map** (task 11.400).
///
/// Esri's rules (their developer page on interactive-map attribution) say the
/// data names should be taken from the service, because *"Attribution can
/// change frequently"*. Until this task the app wrote them as a fixed string
/// in `tile_sources.dart`, and that string had already drifted: World
/// Imagery's own service now names ten sources and the app named four.
///
/// **Where the words come from.** Each Esri [TileSource] carries a
/// [TileSource.creditServiceUrl], the service's own description (a small JSON
/// document, the same host and key the tiles use), and its `copyrightText` is
/// the names, verbatim. This asks once per run of the app per source, keeps
/// what it was told on the phone, and uses that on the next start before the
/// answer arrives. **Until the service has answered, and when it cannot (no
/// network, an expired key, a build with no key), the fixed string in
/// `tile_sources.dart` stands in** and the credit never goes blank.
///
/// A build with no Esri key never asks (`TileSource.isConfigured`), so no
/// test and no night run calls Esri.
class EsriServiceCredit {
  EsriServiceCredit._();

  static final EsriServiceCredit instance = EsriServiceCredit._();

  /// What the service last said, by [TileSource.id]. A map-credit widget
  /// listens to this so the words change when the answer arrives.
  final ValueNotifier<Map<String, String>> texts =
      ValueNotifier<Map<String, String>>(const {});

  final Set<String> _asked = {};

  static String _key(String id) => 'esri_service_credit.$id';

  /// Longer than this is not a credit line; refuse it rather than draw it.
  static const maxLength = 400;

  /// The names to show for [source]: the service's, else its fixed fallback.
  String textFor(TileSource source) =>
      texts.value[source.id] ?? source.attribution;

  /// Whether [textFor] is the service's own words rather than the fallback.
  bool isFromService(TileSource source) => texts.value.containsKey(source.id);

  /// Reads the service's names out of its description document, or null if
  /// the document does not carry usable ones.
  static String? parse(String body) {
    try {
      final json = jsonDecode(body);
      if (json is! Map) return null;
      final text = json['copyrightText'];
      if (text is! String) return null;
      final trimmed = text.trim();
      if (trimmed.isEmpty || trimmed.length > maxLength) return null;
      return trimmed;
    } on FormatException {
      return null;
    }
  }

  /// Makes sure the service has been asked about [source] this run. Safe to
  /// call from every build: it asks at most once, and never for a source that
  /// has no service address or that this build may not ask.
  Future<void> ensure(TileSource source, {http.Client? client}) async {
    final url = source.creditServiceUrl;
    if (url == null || !source.isConfigured) return;
    if (!_asked.add(source.id)) return;
    await _loadSaved(source);
    // The request is bounded by the app's one policy (`request_deadline.dart`),
    // like every other request; no deadline of its own is written here.
    final c = client ?? withRequestDeadlines(http.Client());
    try {
      final response = await c.get(Uri.parse(url));
      if (response.statusCode != 200) return;
      final text = parse(response.body);
      if (text == null) return;
      _set(source.id, text);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key(source.id), text);
    } catch (_) {
      // Offline, a refused key, a slow network: the saved or fixed words stay.
    } finally {
      if (client == null) c.close();
    }
  }

  Future<void> _loadSaved(TileSource source) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_key(source.id));
      if (saved != null && saved.isNotEmpty && !texts.value.containsKey(source.id)) {
        _set(source.id, saved);
      }
    } catch (_) {}
  }

  void _set(String id, String text) {
    texts.value = {...texts.value, id: text};
  }

  /// For tests: forget what was asked and told.
  @visibleForTesting
  void resetForTest() {
    _asked.clear();
    texts.value = const {};
  }
}
