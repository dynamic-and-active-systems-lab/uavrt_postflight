// Copied from TriTrack (github not public)
// lib/features/map/services/tile_sources.dart at commit 90967b6 on
// 2026-12-17; changes: the three not-set-up messages (Esri's two, and the
// saved-maps one) name this app instead of TriTrack and say what is missing.

import 'esri_key.dart';
import 'maptiler_key.dart';

/// **How long an online map's provider lets the app keep its tiles on the
/// disk** (task 11.355). Set per source on [TileSource.keepOnDisk].
enum StreamedKeep {
  /// Not kept on the disk at all. The default, and what a source becomes if
  /// its provider's terms ever stop allowing it: the next launch deletes what
  /// was kept ([StreamedTileCache.tidy]).
  never,

  /// **Exactly as long as the response's caching headers allow, and not a
  /// second longer** — Esri. Esri's terms permit caching "as permitted by the
  /// caching headers"; read on 2026-12-06 its tiles say
  /// `cache-control: max-age=86400` (one day), so an Esri tile is kept for a
  /// day from when it arrived and is never shown after that, online or not.
  byHeaders,

  /// **Public domain** — USGS. Shown with no new request for as long as its
  /// headers call it fresh (`max-age=86400` less its `age`, read 2026-12-06);
  /// after that a connected map asks again, and a map with no connection
  /// still shows it, up to [StreamedTileCache.publicDomainKeep] from when it
  /// arrived (the task's limit; USGS's maps carry no condition on keeping).
  publicDomain,
}

/// A raster tile provider TriTrack can draw, and for MapTiler's, download
/// for offline use, each attributed correctly.
///
/// **Two kinds since task 11.349 (Michael, 2026-12-05).** MapTiler's Topo
/// and Satellite are for **downloads only**: a project's study area
/// is saved from them, and the map draws them from the disk and never asks
/// MapTiler for a tile while it is open. The maps drawn online are
/// **streamed**: USGS's The National Map inside the United States, and
/// Esri's everywhere ([viewOnly]). Streaming MapTiler to anyone who scrolls
/// the world has no ceiling on its cost; USGS is public domain and free, and
/// Esri's free tier stops for the month instead of billing.
///
/// OpenStreetMap's tile policy forbids offline downloads, OpenTopoMap asks
/// for no bulk downloading from its servers, and Esri allows offline basemaps
/// only inside its own SDK — so none of them is ever downloaded, and the
/// areas once saved from OpenStreetMap and OpenTopoMap are removed once on
/// this device (`retired_map_sources.dart`).
class TileSource {
  const TileSource({
    required this.id,
    required this.name,
    required this.category,
    required this.urlTemplate,
    required this.attribution,
    this.shortAttribution,
    this.attributionUrl,
    this.extraAttributionLinks = const [],
    this.subdomains = const [],
    this.maxZoom = 19,
    this.averageTileBytes = TileSource.unmeasuredTileBytes,
    this.needsMapTilerKey = false,
    this.needsEsriKey = false,
    this.viewOnly = false,
    this.tileSize = 256,
    this.zoomOffset = 0,
    this.maxNativeZoom,
    this.poweredBy,
    this.creditServiceUrl,
    this.keepOnDisk = StreamedKeep.never,
  });

  /// **What a tile of this provider takes on disk, on average, for the size
  /// shown before a download.** Measured, not assumed (task 11.340 item 9
  /// set the rule; the figures below replaced its OpenStreetMap ones).
  ///
  /// MapTiler, measured by task 11.343 from area downloads south of
  /// Flagstaff on 2026-10-31 and 2026-11-01 (each saved area's own byte
  /// count over its own tiles, on the Mac and the iPhone):
  ///
  /// - Topo: 13.7 KB over 2,449 tiles at zoom 12–16 (the iPhone's 1,158 took
  ///   13.8 KB).
  /// - Streets: 6.4 KB over 1,792 tiles at zoom 12–16.
  /// - Satellite: 16.3 KB over 2,597 tiles at zoom 12–17 (the iPhone's 2,471
  ///   took 16.2 KB). Zoom 17 is three quarters of those tiles, so the
  ///   zoom 12–16 average may differ a little; nobody has measured it alone.
  ///
  /// **Task 11.348 moved Topo and Streets to `@2x` tiles**, and measured what
  /// that costs on the same ground: Michael's area at zoom 12–16, 254 Topo
  /// and 242 Streets tiles fetched both ways, came to 2.5 and 2.24 times the
  /// bytes. Those ratios on the averages above give the figures below: Topo
  /// 34.3 KB, Streets 14.3 KB. Satellite is unchanged.
  ///
  /// Here KB is 1,000 bytes and the figures below are bytes. One area can
  /// run a quarter either way of these (a town above, a forest below), so a
  /// size shown before a download is an "about".
  ///
  /// What would make these wrong: a provider changing its tile images, or
  /// this app changing what it stores. Re-measure from a real cache; do not
  /// adjust by feel.
  final int averageTileBytes;

  /// The flat figure every provider used before it was measured per provider.
  static const int unmeasuredTileBytes = 15 * 1024;

  /// What [tileCount] tiles of this provider are expected to take on disk.
  int estimateBytes(int tileCount) => tileCount * averageTileBytes;

  /// Stable id, persisted as the user's selection.
  final String id;

  final String name;

  /// Terrain or satellite: which side of the map's switch this source is.
  final TileCategory category;

  /// `{z}`/`{x}`/`{y}`/`{s}` template per flutter_map's `TileLayer`.
  final String urlTemplate;

  /// Required attribution text — every one of these providers' terms require
  /// on-screen credit; never remove the attribution widget.
  final String attribution;

  /// The credit to show on the map when a shortened one is permitted, or
  /// null when this provider's full [attribution] must stay visible.
  ///
  /// **Null is the safe value and the default.** A short form is only set
  /// where the provider's own published terms say in so many words that the
  /// rest may live behind a button. Where they do not, or where they are
  /// ambiguous, this stays null and the whole string stays on the map —
  /// which is the cheap outcome. Task 11.133 read the terms of the providers
  /// of the day (only Esri, since retired, granted one); MapTiler's copyright
  /// page says its maps *"must always visibly show"* the credit, so no
  /// source has one today.
  ///
  /// Whatever this is, the full [attribution] and [attributionUrl] are always
  /// one tap away, from the "ⓘ" beside the credit and from App Info under
  /// More. **The credit gets smaller. It never disappears.**
  final String? shortAttribution;

  final String? attributionUrl;

  /// Further licence pages the full credit links to, after [attributionUrl].
  /// MapTiler's credit is two credits, each with its own page.
  final List<({String label, String url})> extraAttributionLinks;

  /// What is actually painted on the map for this source.
  String get onScreenAttribution => shortAttribution ?? attribution;

  /// Whether the map credit is showing less than the whole story, and so
  /// whether the "ⓘ" beside it has anything the map is not already saying.
  bool get isAbbreviated => shortAttribution != null;
  final List<String> subdomains;
  final int maxZoom;

  /// Whether a request to this provider needs the MapTiler key
  /// (`maptiler_key.dart`).
  final bool needsMapTilerKey;

  /// Whether a request to this provider needs the Esri key (`esri_key.dart`).
  final bool needsEsriKey;

  /// **True for a map that is only ever viewed online: USGS and Esri** (task
  /// 11.349). Such a tile is never part of a saved area, never counted in
  /// one, and never requested by the downloader (`OfflineTileDownloader`
  /// refuses one before any request). Esri's terms allow its tiles for
  /// viewing only, outside its own SDKs. **Since task 11.355** a viewed tile
  /// may be kept a while in a separate cache, for as long as [keepOnDisk]
  /// says (`streamed_tile_cache.dart`).
  final bool viewOnly;

  /// How long a viewed tile of this map may be kept on the disk, outside
  /// every saved area (task 11.355). [StreamedKeep.never] for anything that
  /// is not [viewOnly], and the switch to turn if a provider's terms change.
  final StreamedKeep keepOnDisk;

  /// The pixel size of one tile, for the map's tile layer. 512 for Esri's
  /// static basemap tiles, whose levels are one less than other services'
  /// (their documentation's words), so those are drawn with [zoomOffset] -1.
  final int tileSize;

  /// Added to the map's zoom to get the zoom asked of the service.
  final int zoomOffset;

  /// The deepest zoom this service has tiles for, when it is less than
  /// [maxZoom]: the map enlarges that zoom's tiles above it. USGS has none
  /// above zoom 16 (task 11.349's comparison, 2026-12-05).
  final int? maxNativeZoom;

  /// A second, separate credit the provider requires on the map itself, drawn
  /// at the right-hand end of the credit line: Esri's "Powered by Esri".
  final String? poweredBy;

  /// **Where the provider's own service states the data names** (task 11.400):
  /// Esri's, whose rules say to take them from the service. Null for a
  /// provider whose credit is fixed text (USGS, MapTiler). [attribution] is
  /// then only the fallback until the service has answered
  /// (`esri_service_credit.dart`).
  final String? creditServiceUrl;

  /// **Whether this build may ask this provider for a tile at all.** False
  /// for a MapTiler source in a build given no key — every test, the nightly
  /// and the VM — and then the live map and the downloader both refuse
  /// before any request is made (`cached_tile_provider.dart`,
  /// `offline_tile_downloader.dart`). That refusal, not the absence of a
  /// key in the URL, is what keeps an automated run from ever calling
  /// MapTiler; a request with an empty key would still reach their servers.
  bool get isConfigured =>
      (!needsMapTilerKey || hasMapTilerKey) && (!needsEsriKey || hasEsriKey);

  /// The host every request of this source goes to.
  String get host => Uri.parse(urlTemplate).host;
}

/// **The map's two types: Terrain and Satellite.** A third, Street, was
/// dropped everywhere by Michael on 2026-12-05 (task 11.351): USGS Topo
/// already carries the roads in the United States, and Esri's Outdoor map
/// carries them elsewhere. A stored choice of `street` reads as Terrain
/// (`map_settings_provider.dart`), and saved Street tiles are removed at
/// launch (`RetiredMapSources.silentIds`).
enum TileCategory { terrain, satellite }

/// The built-in list: MapTiler's Topo and Satellite, one per
/// [TileCategory], behind the map's Terrain / Satellite switch.
///
/// **Read from each layer's own `tiles.json` with the key on 2026-10-31
/// (task 11.343), not from memory**: the templates below, the formats
/// (satellite `jpg`, Topo `png`), zoom 0–22, and the credit,
/// which is the same two links on all three.
///
/// **The 256-pixel path on purpose:** MapTiler bills a 512-pixel raster tile
/// from the `/512/` path as four requests and a 256-pixel one as one (task
/// 11.343 measured one request per tile: 13,128 tiles saved plus about 20
/// setup requests matched the dashboard's 13,148).
///
/// **Topo asks for `@2x` on that path** (task 11.348; Streets did too until
/// task 11.351 removed it). A tile from
/// it covers the same ground as a plain one with 512 pixels across, so the map
/// draws it in the same place with no other setting, and words and contour
/// lines stay sharp on a 3× screen, where a 256-pixel tile is stretched three
/// times (Michael: names and contours *"can appear grainy at times"*). The
/// tile's stored size is about two and a half times larger; see
/// [TileSource.averageTileBytes]. Satellite stays plain: it is a photograph.
///
/// **[TileSource.maxZoom] is 19, not the 22 `tiles.json` offers.** Erase
/// visits every zoom up to a source's maximum, so 22 would make it walk 64
/// times the tiles it walks at 19; the download sheet's sliders stop at 19;
/// and every zoom-20–22 tile is a billed request. Above 19 the map enlarges
/// zoom-19 tiles.
///
/// **Every request goes straight to `api.maptiler.com`.** MapTiler's Cloud
/// Terms (6.1) forbid a proxy, and `tile_hosts_test.dart` holds every source
/// to that host. Each request carries [tileUserAgent]
/// (`tile_user_agent.dart`), whose `edu.nau.tritrack` is the key's Allowed
/// User-Agent: a request without it gets 403.
///
/// **The credit stays whole on the map.** MapTiler's copyright page
/// (`maptiler.com/copyright`, read 2026-11-02) says *"Our maps must always
/// visibly show attribution: © MapTiler © OpenStreetMap contributors"*, each
/// linked to its own copyright page; half of it is OpenStreetMap's, whose
/// guidelines also say it must not need a tap to see. Both links are in the
/// full credit behind the "ⓘ" and on App Info. Checked against that page on
/// a schedule by `test/network/tile_credit_freshness_test.dart`.
///
/// **The key is in the URL**, so a tile URL must never be printed into a
/// report or a log that is kept.
abstract final class TileSources {
  static const _mapTilerCredit = '© MapTiler © OpenStreetMap contributors';
  static const _mapTilerCreditUrl = 'https://www.maptiler.com/copyright/';
  static const _openStreetMapCopyright = (
    label: 'OpenStreetMap copyright',
    url: 'https://www.openstreetmap.org/copyright',
  );

  /// The rendered Topo style: contour lines and hillshade are drawn into
  /// the image by MapTiler, so this one layer is the terrain map.
  static const mapTilerTopo = TileSource(
    id: 'maptiler_topo',
    name: 'MapTiler Topo',
    category: TileCategory.terrain,
    urlTemplate:
        'https://api.maptiler.com/maps/topo-v4/256/{z}/{x}/{y}@2x.png?key=$mapTilerKey',
    attribution: _mapTilerCredit,
    attributionUrl: _mapTilerCreditUrl,
    extraAttributionLinks: [_openStreetMapCopyright],
    maxZoom: 19,
    averageTileBytes: 34300,
    needsMapTilerKey: true,
  );

  static const mapTilerSatellite = TileSource(
    id: 'maptiler_satellite',
    name: 'MapTiler Satellite',
    category: TileCategory.satellite,
    urlTemplate:
        'https://api.maptiler.com/maps/satellite-v4/256/{z}/{x}/{y}.jpg?key=$mapTilerKey',
    attribution: _mapTilerCredit,
    attributionUrl: _mapTilerCreditUrl,
    extraAttributionLinks: [_openStreetMapCopyright],
    maxZoom: 19,
    averageTileBytes: 16300,
    needsMapTilerKey: true,
  );

  // --- Streamed, for viewing online only (task 11.349) ---------------------
  //
  // **USGS, read 2026-12-05 from each service's own description page**
  // (`basemap.nationalmap.gov/arcgis/rest/services/<name>/MapServer`): one
  // fused cache in Web Mercator, 256-pixel tiles, `tile/{z}/{y}/{x}` (row
  // before column, as every ArcGIS tile service), no key. The page lists
  // levels to 23, but **there are no tiles above zoom 16** (the planning
  // session's comparison at 35.2434, −111.6388, 2026-12-05), so zoom 16 is
  // enlarged above it. Public domain; the credit is the service's own
  // "Copyright Text", shortened on the map to the name USGS asks for — a
  // short form is fine for a public-domain work, and the whole of it is one
  // tap away. **USGS's own "acknowledging or crediting" page was read on
  // 2026-12-05 (task 11.350)** and asks, for data used at no cost, for a line
  // of the form *"(Product or data name) courtesy of the U.S. Geological
  // Survey"*; the full credit ends with that. The sentence this credit carried
  // before (*"Map services and data available from U.S. Geological Survey,
  // National Geospatial Program."*) was written from memory and is on no page
  // that was read, so it is gone. The short form on the map stays the name
  // USGS asks for ("USGS The National Map"), as the page calls its examples
  // "such as" and the work is public domain; the courtesy line is in the
  // full credit, one tap away. The service's own text also ends with a
  // "Data refreshed <month year>" note that changes every refresh and is not
  // a credit, so it is not carried.
  static const _usgsAcknowledgment =
      'Courtesy of the U.S. Geological Survey.';
  static const _usgsUrl =
      'https://www.usgs.gov/programs/national-geospatial-program/national-map';

  /// USGS Topo: the Terrain map online inside the United States (it draws
  /// roads as well as contours, which is why there is no Street map).
  static const usgsTopo = TileSource(
    id: 'usgs_topo',
    name: 'USGS Topo',
    category: TileCategory.terrain,
    urlTemplate:
        'https://basemap.nationalmap.gov/arcgis/rest/services/USGSTopo/MapServer/tile/{z}/{y}/{x}',
    attribution:
        'USGS The National Map: National Boundaries Dataset, 3DEP Elevation '
        'Program, Geographic Names Information System, National Hydrography '
        'Dataset, National Land Cover Database, National Structures Dataset, '
        'and National Transportation Dataset; USGS Global Ecosystems; U.S. '
        'Census Bureau TIGER/Line data; USFS Road data; Natural Earth Data; '
        'U.S. Department of State HIU; NOAA National Centers for '
        'Environmental Information. $_usgsAcknowledgment',
    shortAttribution: 'USGS The National Map',
    attributionUrl: _usgsUrl,
    maxNativeZoom: 16,
    viewOnly: true,
    keepOnDisk: StreamedKeep.publicDomain,
  );

  /// USGS Imagery: the Satellite map online inside the United States.
  static const usgsImagery = TileSource(
    id: 'usgs_imagery',
    name: 'USGS Imagery',
    category: TileCategory.satellite,
    urlTemplate:
        'https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer/tile/{z}/{y}/{x}',
    attribution:
        'USDA, USGS The National Map: Orthoimagery. $_usgsAcknowledgment',
    shortAttribution: 'USGS The National Map: Orthoimagery',
    attributionUrl: _usgsUrl,
    maxNativeZoom: 16,
    viewOnly: true,
    keepOnDisk: StreamedKeep.publicDomain,
  );

  // **Esri, read 2026-12-05 from Esri's developer documentation.**
  //
  // - World Imagery: the "Map tile services" list
  //   (`developers.arcgis.com/rest/basemap-styles/service-data/`) gives
  //   `ibasemaps-api.arcgis.com/…/World_Imagery/MapServer/tile/{z}/{y}/{x}`
  //   with `token=`. 256-pixel tiles, the ArcGIS standard.
  // - Topo: the Static Basemap Tiles service, 512-pixel PNG,
  //   levels 0–22, `token=`. **That service has no topographic style** (its
  //   list, read the same day: navigation, streets, outdoor, light-gray,
  //   dark-gray, imagery-labels, community and others), and the World
  //   Topographic tile service is not in the list a Location Platform key
  //   can reach. **`arcgis/outdoor` stands in for Topo**: Esri's style for
  //   outdoor use, with relief, contours and trails. A judgment call of task
  //   11.349, to be confirmed by Michael.
  //
  // **Credit.** Esri's static-tiles page: *"Applications that use this
  // service must display both basemap and data attribution."* So "Powered by
  // Esri" ([TileSource.poweredBy], at the right-hand end of the credit line)
  // and the data sources on the map. **Since task 11.400 the names on screen
  // are the ones Esri's own service states** (`creditServiceUrl`, read by
  // `esri_service_credit.dart`), cut to one line with the full list a tap
  // away; the strings below are only what shows until the service answers or
  // when it cannot. The data sources for Outdoor
  // are the ones the style's own page lists; World Imagery's are
  // the ones Esri's public World Imagery service gave the planning session's
  // comparison, **confirmed on 2026-12-05 (task 11.350)** against the same
  // service's public description (*"Source: Esri, Vantor, Earthstar
  // Geographics, and the GIS User Community"*); the keyed copy's own
  // description needs a key to read and was not. **Esri's attribution page
  // was read in a browser the same day**: "Powered by Esri" must be clearly
  // displayed on the map, not covered or obstructed, and easily discoverable;
  // *bottom-right of the main application* is a recommendation, and so are
  // the prefix "Sources:" and a font size of 12 px or larger (the credit is
  // set at 10 and says nothing for or against that; see the task's report).
  static const _poweredByEsri = 'Powered by Esri';
  static const _esriAttributionUrl =
      'https://developers.arcgis.com/documentation/esri-and-data-attribution/';
  static const _esriVectorSources =
      'Esri, TomTom, Garmin, FAO, NOAA, USGS, © OpenStreetMap contributors, '
      'and the GIS User Community';
  static const _esriStatic =
      'https://static-map-tiles-api.arcgis.com/arcgis/rest/services/static-basemap-tiles-service/v1';

  /// Esri World Imagery: the Satellite map online outside the United States,
  /// and the alternative to USGS inside it (a sharper capture at zoom 17 at
  /// the comparison's point).
  static const esriImagery = TileSource(
    id: 'esri_imagery',
    name: 'Esri World Imagery',
    category: TileCategory.satellite,
    urlTemplate:
        'https://ibasemaps-api.arcgis.com/arcgis/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}?token=$esriKey',
    attribution: 'Esri, Vantor, Earthstar Geographics, and the GIS User Community',
    attributionUrl: _esriAttributionUrl,
    poweredBy: _poweredByEsri,
    creditServiceUrl:
        'https://ibasemaps-api.arcgis.com/arcgis/rest/services/World_Imagery/MapServer?f=json&token=$esriKey',
    needsEsriKey: true,
    viewOnly: true,
    keepOnDisk: StreamedKeep.byHeaders,
  );

  /// Esri Outdoor, standing in for Topo (see above). **512-pixel tiles one
  /// zoom down**: the providers add [zoomOffset] to the map's zoom
  /// (`CachedTileProvider.serviceZoom`, task 11.351), or every tile is asked
  /// for from the wrong place on the world.
  static const esriTopo = TileSource(
    id: 'esri_outdoor',
    name: 'Esri Outdoor',
    category: TileCategory.terrain,
    urlTemplate:
        '$_esriStatic/arcgis/outdoor/static/tile/{z}/{y}/{x}?token=$esriKey',
    attribution: _esriVectorSources,
    attributionUrl: _esriAttributionUrl,
    poweredBy: _poweredByEsri,
    creditServiceUrl: '$_esriStatic/arcgis/outdoor/static?f=json&token=$esriKey',
    needsEsriKey: true,
    viewOnly: true,
    keepOnDisk: StreamedKeep.byHeaders,
    tileSize: 512,
    zoomOffset: -1,
  );

  /// **The sources a project's area is downloaded from: MapTiler's, one per
  /// [TileCategory], in the order the map-type switch shows them.** Every
  /// saved area, Erase, the per-area Update and the download sheets take
  /// their sources from here, and only from here.
  static const downloadable = [mapTilerTopo, mapTilerSatellite];

  /// The maps drawn online, never downloaded ([TileSource.viewOnly]).
  static const streamed = [
    usgsTopo,
    usgsImagery,
    esriTopo,
    esriImagery,
  ];

  /// Every map this version can draw, for the credits (App Info) and the
  /// checks that hold every credit on screen.
  static const all = [...downloadable, ...streamed];

  /// The saved (MapTiler) map of [category].
  static TileSource downloadableFor(TileCategory category) =>
      downloadable.firstWhere((s) => s.category == category);

  /// Whether this build can download maps at all: false in a build given no
  /// MapTiler key, which then says so on the download sheets.
  static bool get configured => downloadable.every((s) => s.isConfigured);

  /// What a map says when it would draw Esri's map and this build has no
  /// Esri key: outside the United States there is then no online map.
  static const String esriNotConfiguredMessage =
      'The online map is not set up in this build of the field review app.';

  /// The rest of it, one tap behind [esriNotConfiguredMessage].
  static const String esriNotConfiguredDetail =
      'This copy was built without the key Esri\'s maps need, so it shows no '
      'online map. Saved maps still draw where they were downloaded. Build '
      'it with --dart-define-from-file pointing at the file that holds '
      'ESRI_KEY.';

  /// What the download sheets say when [configured] is false. **Plain and
  /// with no cause it cannot support**: a build without a key is a
  /// developer's or test build, and the one action is to get the version that
  /// has maps. Since task 11.349 such a build still draws the online maps.
  static const String notConfiguredMessage =
      'Saved maps are not set up in this build of the field review app: it '
      'was built without the MapTiler key that map downloads need.';

  /// The downloadable source with [id], or null if this build has none by
  /// that id. **Only [downloadable]**: this is how a saved area's recorded
  /// source is looked up, and a streamed source can never have a saved area
  /// (task 11.349), so an id of one is as unknown here as a retired one.
  static TileSource? tryById(String id) =>
      downloadable.where((s) => s.id == id).firstOrNull;

  /// The source with [id]. **Throws for an unknown id rather than
  /// substituting a default.** Task 11.231: this used to fall back to
  /// OpenStreetMap (since retired) silently, which let a test pass while deleting the
  /// wrong source's tiles entirely (11.230's fixture asked for `'osm'`,
  /// got OpenStreetMap back, and the delete went looking under
  /// `tiles/osm_standard/` while the files were under `tiles/osm/`, so
  /// nothing was removed at all and the neighbour "survived" because
  /// nothing had happened to it). A lookup that cannot fail is a lookup
  /// that cannot be trusted. Callers that can show an unknown id to a
  /// person (a manifest entry) should use [tryById] instead and say so.
  static TileSource byId(String id) {
    final source = tryById(id);
    if (source == null) {
      throw ArgumentError.value(id, 'id', 'No tile source with this id');
    }
    return source;
  }
}
