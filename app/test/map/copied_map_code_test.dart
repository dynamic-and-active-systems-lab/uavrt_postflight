// Tests for the changes made to the map code copied from TriTrack.
import 'package:flutter_test/flutter_test.dart';
import 'package:uavrt_field_review/features/map/services/cached_tile_provider.dart';
import 'package:uavrt_field_review/features/map/services/esri_key.dart';
import 'package:uavrt_field_review/features/map/services/maptiler_key.dart';
import 'package:uavrt_field_review/features/map/services/tile_sources.dart';
import 'package:uavrt_field_review/features/map/services/tile_user_agent.dart';
import 'package:uavrt_field_review/features/map/widgets/offline_gray_words.dart';

void main() {
  group('tile sources', () {
    test('the online maps are never MapTiler, and are view-only', () {
      for (final s in TileSources.streamed) {
        expect(s.host, isNot(contains('maptiler')), reason: s.id);
        expect(s.viewOnly, isTrue, reason: s.id);
      }
    });

    test('saved maps come from MapTiler only, and need its key', () {
      expect(TileSources.downloadable.map((s) => s.id),
          ['maptiler_topo', 'maptiler_satellite']);
      for (final s in TileSources.downloadable) {
        expect(s.host, 'api.maptiler.com');
        expect(s.viewOnly, isFalse);
        expect(s.isConfigured, hasMapTilerKey);
      }
      expect(TileSources.configured, hasMapTilerKey);
    });

    test('the Esri maps need the Esri key, and only that decides', () {
      for (final s in [TileSources.esriImagery, TileSources.esriTopo]) {
        expect(s.needsEsriKey, isTrue);
        expect(s.isConfigured, hasEsriKey);
        expect(s.poweredBy, 'Powered by Esri');
      }
      expect(TileSources.usgsImagery.isConfigured, isTrue);
    });

    test('the not-set-up messages name this app, not TriTrack', () {
      for (final m in [
        TileSources.esriNotConfiguredMessage,
        TileSources.esriNotConfiguredDetail,
        TileSources.notConfiguredMessage,
      ]) {
        expect(m, isNot(contains('TriTrack')));
      }
      expect(TileSources.esriNotConfiguredMessage, contains('field review'));
      expect(TileSources.notConfiguredMessage, startsWith('Saved maps are not set up'));
    });
  });

  group('user agent', () {
    test('carries the MapTiler key\'s allowed agent, which is this app', () {
      expect(mapTilerAllowedUserAgent, 'edu.nau.uavrt_field_review');
      expect(tileUserAgent, contains(mapTilerAllowedUserAgent));
    });

    test('identifies this app and never TriTrack', () {
      expect(tileUserAgent, contains('edu.nau.uavrt_field_review'));
      expect(tileUserAgent.toLowerCase(), isNot(contains('tritrack')));
      expect(tileRequestHeaders(), {'User-Agent': tileUserAgent});
    });

    test('is the header the live tile provider sends', () {
      final provider = StreamedTileProvider(source: TileSources.esriImagery);
      expect(provider.headers['User-Agent'], tileUserAgent);
    });
  });

  group('streamed tile provider', () {
    test('streams a view-only map and refuses any other', () {
      expect(StreamedTileProvider(source: TileSources.esriImagery).mayStream,
          isTrue);
      const notViewOnly = TileSource(
        id: 'stand_in',
        name: 'Stand-in',
        category: TileCategory.satellite,
        urlTemplate: 'https://example.invalid/{z}/{x}/{y}.png',
        attribution: 'none',
      );
      expect(StreamedTileProvider(source: notViewOnly).mayStream, isFalse);
      expect(
        StreamedTileProvider(source: TileSources.mapTilerSatellite).mayStream,
        isFalse,
      );
    });
  });

  test('the offline gray says only that there is no connection', () {
    expect(OfflineGrayWords.words, 'No connection');
  });
}
