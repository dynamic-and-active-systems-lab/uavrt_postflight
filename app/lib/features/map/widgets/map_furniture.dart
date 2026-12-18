// Copied from TriTrack (github not public)
// lib/features/map/widgets/map_furniture.dart at commit 90967b6 on
// 2026-12-17; changes: an excerpt, not the whole file: kept the file's
// opening comment, MapAttribution with showMapAttributionSheet,
// showTilesNotLoadingSheet, showMapNoticeSheet, MapNoticeBanner,
// TilesNotLoadingBand, AttributionLink, MapScaleBar, MapNorthArrow and
// MapTypeToggle, each unchanged except that the attribution sheet's last
// sentence no longer points at TriTrack's More > App Info page; left out
// CoordinateReadout, MapReadoutLine and MapBottomReadoutColumn (they need
// GPS and TriTrack's coordinate formats), MapLegendCard, MeasureButton,
// MapLegendButton, MapLayersButton, MeasureResultCard, PredictModeBanner and
// StudyAreaIcon (TriTrack-only); imports cut to match.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format/distance_units.dart';
import '../../../core/theme/new_look.dart';
import '../../../widgets/segmented_toggle.dart';
import 'map_glass.dart';
import 'map_ink.dart';
import '../services/esri_service_credit.dart';
import '../services/tile_fetch_health.dart';
import '../services/tile_sources.dart';
import '../services/scale_bar_math.dart';

/// Shared "map furniture" overlay widgets (design doc "Map Furniture"),
/// factored out of the Main Map so the Position Estimation map presents the
/// same scale bar / north arrow / coordinate readout / legend / measure
/// controls — same code, so the two maps can never visually drift apart.

/// The tile provider's required on-screen credit, wrapped rather than clipped.
///
/// Task 11.95: this replaces flutter_map's `SimpleAttributionWidget`, which
/// lays its credit out in one non-wrapping `Row`. With the default Terrain
/// basemap — whose credit string is the long one — that row ran 61 logical
/// pixels off the right-hand edge of a 6.9-inch iPhone. A debug build paints
/// the yellow-and-black overflow stripes over it; a release build silently
/// clips the tail, which is the worse of the two, because showing the credit
/// is a condition of the OpenStreetMap and OpenTopoMap tile licences and a
/// credit running off the edge of the screen is arguably not shown at all.
///
/// Two changes make the whole string fit at phone width. The text wraps to as
/// many lines as it needs, and flutter_map's own `flutter_map | ©` prefix is
/// gone: that prefix is package branding rather than a licence condition, and
/// at the default body text size it was eating roughly a third of the width
/// the licence text needed.
///
/// Deliberately no `maxLines` and no `overflow` — the whole credit is the
/// point, so this takes the height it needs instead of losing its tail. It
/// fills the width it is given, so the caller controls where it wraps by
/// choosing the `Positioned` insets (both maps keep it clear of the
/// bottom-right controls).
/// Task 11.133 item 2 adds the "ⓘ" beside the credit, and it is worth being
/// exact about what that button did and did not buy, because Michael's
/// question was "do we need the map info bars at all?"
///
/// **The answer is yes, and the band does not get any shorter.** Showing the
/// credit is a condition of the tile licences, not decoration. Task 11.133
/// read the terms of the providers of the day (OpenStreetMap, OpenTopoMap
/// and Esri, since retired by task 11.341); MapTiler's copyright page says
/// its maps *"must always visibly show"* © MapTiler © OpenStreetMap
/// contributors. The verdict is recorded on the sources in
/// `tile_sources.dart`, which is where somebody changing a credit will be
/// standing.
///
/// What the "ⓘ" is for, then, is not shrinking — it is the *"way to access
/// more information, including origin and licence of the data"* that the OSM
/// attribution guidelines require. It opens the full credit for the basemap
/// being drawn, with links to each credit's own licence page, and points at
/// App Info for all of them.
class MapAttribution extends StatefulWidget {
  const MapAttribution({
    super.key,
    required this.source,
    this.also = const [],
    this.onShowDetails,
  });

  /// The basemap currently being drawn. Takes the whole source rather than a
  /// string so this widget can tell an abbreviated credit from a complete one
  /// — see [TileSource.isAbbreviated] — instead of the caller deciding.
  final TileSource source;

  /// Further maps on screen with [source] (task 11.349): the project's saved
  /// MapTiler map, drawn over the online one wherever an area was downloaded.
  /// Each is credited on the same line.
  final List<TileSource> also;

  /// The credit line's words for [sources], **except Esri's** (task 11.400):
  /// each other map's on-screen credit, in order, once each. These stay whole
  /// and wrap. Shared with [MapBottomReadoutColumn.heightFor], which must
  /// measure the same words.
  static String creditFor(List<TileSource> sources) {
    final seen = <String>{};
    return [
      for (final s in sources)
        if (s.poweredBy == null && seen.add(s.onScreenAttribution))
          s.onScreenAttribution,
    ].join(' · ');
  }

  /// **Esri's data names** for [sources], if any of them is an Esri map
  /// (task 11.400): the service's own words once it has answered, the fixed
  /// ones until then (`esri_service_credit.dart`). Drawn on one line, cut with
  /// an ellipsis, and in full on a tap.
  static String? esriNamesFor(List<TileSource> sources) {
    final seen = <String>{};
    final names = [
      for (final s in sources)
        if (s.poweredBy != null)
          if (seen.add(EsriServiceCredit.instance.textFor(s)))
            EsriServiceCredit.instance.textFor(s),
    ];
    return names.isEmpty ? null : names.join(' · ');
  }

  /// The separate credit drawn at the right-hand end of Esri's line, if any
  /// of [sources] requires one: Esri's "Powered by Esri". **Always whole**
  /// (task 11.400): it is the part of Esri's credit that must not be cut.
  static String? poweredByFor(List<TileSource> sources) =>
      sources.map((s) => s.poweredBy).nonNulls.firstOrNull;

  /// The style of [poweredByFor]'s words.
  static const poweredByStyle = TextStyle(
    fontSize: fontSize,
    fontWeight: FontWeight.w600,
  );

  /// The style of the credit's names.
  static const namesStyle = TextStyle(
    fontSize: fontSize,
    fontWeight: FontWeight.w500,
  );

  /// **How tall Esri's one line is** at [width], in this context's text size:
  /// the height of *Powered by Esri*, which does not wrap on a phone and is
  /// the tallest word on the line. Shared by the widget and by
  /// [MapBottomReadoutColumn.heightFor], so the two cannot disagree.
  static double esriLineHeight(
    BuildContext context,
    String poweredBy, {
    required double width,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: poweredBy,
        style: DefaultTextStyle.of(context).style.merge(poweredByStyle),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: math.max(0, width));
    final height = painter.height;
    painter.dispose();
    return height;
  }

  /// Opens the full attribution. Null hides the "ⓘ", which is only correct
  /// where the surface genuinely cannot present one; both maps supply it.
  final VoidCallback? onShowDetails;

  /// The width reserved at the right-hand end of the credit line for the
  /// "ⓘ", when there is one.
  static const iconSlot = 24.0;

  /// The credit box's own padding, and the size its text is set at. Shared
  /// with [MapBottomReadoutColumn.heightFor], which has to know how tall this
  /// credit will be *before* it is laid out — the credit wraps, and this
  /// whole task exists because somebody predicted a wrapping sentence once
  /// (task 11.148).
  ///
  /// **Task 11.391: 13 points, white with a dark shadow, no box** (the new
  /// look; Michael: "the map credit stays at 13"). It was 10 points in a
  /// white box; `small_text_floor_test.dart` did not see that size, because
  /// it was written `fontSize = 10.0` rather than `fontSize: 10` — the guard
  /// reads both spellings now.
  static const padding = EdgeInsets.fromLTRB(2, 1, 2, 1);
  static const fontSize = NewLook.mapCreditSize;

  @override
  State<MapAttribution> createState() => _MapAttributionState();
}

class _MapAttributionState extends State<MapAttribution> {
  /// Whether Esri's full list of names is showing (task 11.400).
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _askService();
  }

  @override
  void didUpdateWidget(MapAttribution oldWidget) {
    super.didUpdateWidget(oldWidget);
    _askService();
  }

  /// Esri's names come from Esri's service; ask it (once per run and source;
  /// never in a build with no Esri key).
  void _askService() {
    for (final s in [widget.source, ...widget.also]) {
      EsriServiceCredit.instance.ensure(s);
    }
  }

  void _fold() {
    if (_expanded) setState(() => _expanded = false);
  }

  /// **Esri's line** (task 11.400): the data names cut with an ellipsis where
  /// they run out of room, *Powered by Esri* kept whole at the right-hand end,
  /// and a tap for the full list. Esri's rules allow the names to be an
  /// expandable list on a small screen and require *Powered by Esri* to stay
  /// visible and unobstructed.
  Widget _esriLine(
    BuildContext context, {
    required String names,
    required String poweredBy,
    required MapInk ink,
  }) {
    final namesStyle = MapAttribution.namesStyle.copyWith(
      color: ink.text,
      shadows: ink.shadows,
    );
    final poweredStyle = MapAttribution.poweredByStyle.copyWith(
      color: ink.text,
      shadows: ink.shadows,
    );
    if (_expanded) {
      // The full list grows upward over the map and takes no room in the
      // layout, so the panels measured above this line do not move. It sits
      // on a dark chip so it reads over any map.
      return TapRegion(
        onTapOutside: (_) => _fold(),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final line = MapAttribution.esriLineHeight(
              context,
              poweredBy,
              width: constraints.maxWidth,
            );
            const onChip = Color(0xFFFFFFFF);
            return SizedBox(
              height: line,
              child: OverflowBox(
                alignment: Alignment.bottomLeft,
                minHeight: 0,
                maxHeight: double.infinity,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _fold,
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: const Color(0xB3000000),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          names,
                          key: const ValueKey('esri-credit-full'),
                          softWrap: true,
                          style: MapAttribution.namesStyle
                              .copyWith(color: onChip),
                        ),
                        Text(
                          poweredBy,
                          textAlign: TextAlign.right,
                          softWrap: true,
                          style: MapAttribution.poweredByStyle
                              .copyWith(color: onChip),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _expanded = true),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Powered by Esri takes the room it needs, whole; the names have
          // what is left. (Only on a width no phone has does it wrap.)
          final poweredPainter = TextPainter(
            text: TextSpan(
              text: poweredBy,
              style: DefaultTextStyle.of(context).style.merge(poweredStyle),
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
          )..layout();
          final poweredWidth = math.min(
            poweredPainter.width + 1,
            constraints.maxWidth - 6,
          );
          poweredPainter.dispose();
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  names,
                  key: const ValueKey('esri-credit-names'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: namesStyle,
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: math.max(0, poweredWidth),
                child: Text(
                  poweredBy,
                  textAlign: TextAlign.right,
                  softWrap: true,
                  style: poweredStyle,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // **Task 11.394 item 3: the credit's ink follows the map under it** —
    // dark with a light edge over Terrain, white with a dark edge over
    // Satellite. 11.391 had it white over both, and over Terrain white is
    // close to invisible. The map is the same imagery whichever mode the
    // phone is in, so the mode does not enter into it.
    final ink = MapInk.forCategory(widget.source.category);
    final sources = [widget.source, ...widget.also];
    final onShowDetails = widget.onShowDetails;
    final others = MapAttribution.creditFor(sources);
    final poweredBy = MapAttribution.poweredByFor(sources);
    // **This widget takes a pointer in exactly one place, and does so itself
    // rather than asking its callers to.**
    //
    // The Main Map's bottom band is wrapped in an `IgnorePointer`, for two
    // reasons that both still hold: a pan starting on the scale bar should pan
    // the map, and task 11.131's bearing tip, dragged out over this band, must
    // still be grabbable to pull it back. A button cannot work inside an
    // `IgnorePointer` — so the credit's own text and backing stay inside one
    // here, and only the "ⓘ" sits outside it, as a `Stack` overlay in a slot
    // the `Row` has already reserved.
    //
    // **Task 11.400: Esri's line is the second place that takes a tap** (it
    // opens the full list of names), so it sits outside the `IgnorePointer`
    // too, and covers only its own line. USGS's and MapTiler's text still
    // takes none.
    //
    // Doing it here rather than at the call sites is deliberate: there are two
    // maps, and a rule that lives in a widget cannot be got wrong by the
    // second one. The cost is a roughly 22-pixel square at the right-hand end
    // of the credit line that swallows a drag; `bearing_tip_drag_test.dart`
    // holds the handle grabbable, and `map_screen_overlap_test.dart` holds the
    // band clear of the panels.
    return ValueListenableBuilder<Map<String, String>>(
      valueListenable: EsriServiceCredit.instance.texts,
      builder: (context, _, _) {
        final esriNames = MapAttribution.esriNamesFor(sources);
        return Stack(
          children: [
            Container(
              width: double.infinity,
              padding: MapAttribution.padding,
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (others.isNotEmpty)
                          IgnorePointer(
                            child: Text(
                              others,
                              softWrap: true,
                              style: MapAttribution.namesStyle.copyWith(
                                color: ink.text,
                                shadows: ink.shadows,
                              ),
                            ),
                          ),
                        if (esriNames != null && poweredBy != null)
                          _esriLine(
                            context,
                            names: esriNames,
                            poweredBy: poweredBy,
                            ink: ink,
                          ),
                      ],
                    ),
                  ),
                  if (onShowDetails != null)
                    const SizedBox(width: MapAttribution.iconSlot),
                ],
              ),
            ),
            if (onShowDetails != null)
              Positioned(
                right: 2,
                top: 0,
                bottom: 0,
                width: MapAttribution.iconSlot,
                child: Center(
                  child: Semantics(
                    button: true,
                    label: 'Map credit and license',
                    child: InkResponse(
                      onTap: onShowDetails,
                      radius: 14,
                      child: Icon(
                        Icons.info_outline,
                        size: 15,
                        color: ink.text,
                        shadows: ink.shadows,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The full credit for [source], with its provider's own licence page.
///
/// **The credit gets smaller; it never disappears** — this is where the part
/// that is not on the map lives, and it is reachable in one tap from the map
/// and from App Info under More.
Future<void> showMapAttributionSheet(
  BuildContext context,
  TileSource source, {
  List<TileSource> also = const [],
}) {
  return showModalBottomSheet<void>(
    // Above the floating tab bar (task 11.391).
    useRootNavigator: true,
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final s in [source, ...also]) ...[
              Text(
                s.name,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (s.poweredBy != null) Text(s.poweredBy!),
              SelectableText(EsriServiceCredit.instance.textFor(s)),
              const SizedBox(height: 12),
              if (s.attributionUrl != null)
                AttributionLink(
                  label: 'License and data sources',
                  url: s.attributionUrl!,
                ),
              for (final link in s.extraAttributionLinks)
                AttributionLink(label: link.label, url: link.url),
              const SizedBox(height: 8),
            ],
            Text(
              'Each map\'s credit must stay on screen: a condition of using '
              'it.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    ),
  );
}

/// What "new map tiles are not arriving" means, one tap behind the band that
/// says it.
///
/// **Task 11.134 item 1.** Shared rather than written into the Main Map,
/// because the counting behind it is process-wide — every live tile in the
/// app is fetched through one provider — so any map that decides to show the
/// band gets the same explanation without a second copy of these words.
Future<void> showTilesNotLoadingSheet(BuildContext context) =>
    showMapNoticeSheet(
      context,
      title: TileFetchHealth.notLoadingMessage,
      detail: TileFetchHealth.notLoadingDetail,
    );

/// The rest of a [MapNoticeBanner]'s sentence, one tap behind it.
Future<void> showMapNoticeSheet(
  BuildContext context, {
  required String title,
  required String detail,
}) {
  return showModalBottomSheet<void>(
    // Above the floating tab bar (task 11.391).
    useRootNavigator: true,
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Text(
              detail,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    ),
  );
}

/// A small card over a map saying one thing the map itself cannot.
///
/// **Task 11.135 lifted this out of `map_screen.dart`**, where it was the
/// private `_NothingToShowBanner`. It moved because a second, third and
/// fourth map now need the *same* sentence — "new map tiles are not
/// arriving" — and this project's rule is that a shape repeated at several
/// call sites is a shape that drifts at several call sites. One widget, so
/// five maps cannot end up saying the same thing four different ways.
///
/// Deliberately not sized: it takes the width its parent gives it and the
/// height its text needs, so a caller that stacks it in a column pays exactly
/// what it costs and a screen-space budget can measure it.
class MapNoticeBanner extends StatelessWidget {
  const MapNoticeBanner({
    super.key,
    required this.message,
    this.bannerKey = const ValueKey('map-nothing-to-show'),
    this.icon = Icons.location_off_outlined,
    this.onTap,
  });

  final String message;
  final ValueKey<String> bannerKey;
  final IconData icon;

  /// Where the rest of the sentence lives, when there is more than fits.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final card = Container(
      key: bannerKey,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(10),
        boxShadow: const [
          BoxShadow(color: Colors.black26, blurRadius: 6, offset: Offset(0, 2)),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: scheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 6),
            Icon(Icons.info_outline, size: 14, color: scheme.onSurfaceVariant),
          ],
        ],
      ),
    );
    final handler = onTap;
    if (handler == null) return card;
    return InkWell(
      onTap: handler,
      borderRadius: BorderRadius.circular(10),
      child: card,
    );
  }
}

/// "New map tiles are not arriving", on whichever map chooses to say it —
/// and nothing at all the rest of the time.
///
/// **Task 11.134 built the signal and connected one screen; task 11.135
/// decided the other five one at a time.** The verdicts, with what each one
/// measured, are in that task's entry and repeated on each screen beside the
/// call (or beside the deliberate absence of one). What is shared is this:
/// the band listens to the process-wide [TileFetchHealth] rather than to any
/// per-screen counter, costs nothing while tiles are arriving or while the
/// region is fully cached — a cache hit is reported as neither outcome — and
/// keeps the same words and the same one-tap explanation everywhere.
///
/// **The key is per screen, supplied by the caller**, because each screen's
/// space-budget test has to find its own band.
class TilesNotLoadingBand extends StatelessWidget {
  const TilesNotLoadingBand({
    super.key,
    required this.bannerKey,
    this.padding = EdgeInsets.zero,
  });

  final ValueKey<String> bannerKey;

  /// Spacing that appears **only when the band does**, so a caller stacking
  /// it in a column does not pay a gap on the ordinary day when tiles are
  /// arriving and this widget occupies nothing.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final health = TileFetchHealth.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([health.failing, health.notConfigured]),
      builder: (context, _) {
        // Task 11.341: a build given no key says that, in the same place and
        // the same size as the network sentence, because it is the known
        // cause of the same empty map. It wins over "not arriving": nothing
        // was asked for, so the network sentence would name a cause that is
        // not there. Since task 11.349 the only map a build can lack a key
        // for while drawing it is Esri's (MapTiler is drawn from the disk).
        if (health.notConfigured.value) {
          return Padding(
            padding: padding,
            child: MapNoticeBanner(
              bannerKey: bannerKey,
              icon: Icons.map_outlined,
              message: TileSources.esriNotConfiguredMessage,
              onTap: () => showMapNoticeSheet(
                context,
                title: TileSources.esriNotConfiguredMessage,
                detail: TileSources.esriNotConfiguredDetail,
              ),
            ),
          );
        }
        if (health.failing.value) {
          return Padding(
            padding: padding,
            child: MapNoticeBanner(
              bannerKey: bannerKey,
              icon: Icons.cloud_off_outlined,
              message: TileFetchHealth.notLoadingMessage,
              onTap: () => showTilesNotLoadingSheet(context),
            ),
          );
        }
        return const SizedBox.shrink();
      },
    );
  }
}

/// A provider's licence page, opened in the browser.
///
/// **Says so when it cannot open**, rather than doing nothing. A dead link in
/// an attribution block is not a cosmetic failure: *"there needs to be a way
/// to access more information, including origin and licence of the data"* is
/// a condition of the OpenStreetMap tile licence, and a button that silently
/// does nothing is not a way. The URL is shown either way, so somebody can
/// always type it.
class AttributionLink extends StatelessWidget {
  const AttributionLink({super.key, required this.label, required this.url});
  final String label;
  final String url;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        icon: const Icon(Icons.open_in_new, size: 16),
        label: Text(label),
        onPressed: () async {
          final messenger = ScaffoldMessenger.maybeOf(context);
          var opened = false;
          try {
            opened = await launchUrl(
              Uri.parse(url),
              mode: LaunchMode.externalApplication,
            );
          } catch (_) {
            opened = false;
          }
          if (!opened) {
            messenger?.showSnackBar(
              SnackBar(
                content: Text('Could not open a browser. The address is $url'),
              ),
            );
          }
        },
      ),
    );
  }
}

/// Cartographic scale bar. Pure meters-per-pixel math lives in [ScaleBarMath]
/// so it's unit-testable without a live map; this just renders bracket + label.
class MapScaleBar extends StatelessWidget {
  const MapScaleBar({
    super.key,
    required this.latitude,
    required this.zoom,
    this.ink = MapInk.onSatellite,
    this.units = DistanceUnits.meters,
  });
  final double latitude;
  final double zoom;

  /// The bracket's and the label's color and edge, which follow the map.
  final MapInk ink;

  /// Meters or feet (task 11.394).
  final DistanceUnits units;

  /// The bracket beside the label, the gap between them, and the label's
  /// text size. Shared with [MapBottomReadoutColumn.heightFor] rather than
  /// written twice (task 11.148): the bracket is a fixed number of pixels,
  /// the label is not.
  ///
  /// **Task 11.391:** the bracket and its label share one line, the label at
  /// 13 points; they were a bracket over a 10-point label in its own box.
  static const bracketHeight = 7.0;
  static const bracketToLabelGap = 6.0;
  static const labelPadding = EdgeInsets.zero;
  static const fontSize = NewLook.mapReadoutTextSize;
  static const labelStyle =
      TextStyle(fontSize: fontSize, fontWeight: FontWeight.w500);

  @override
  Widget build(BuildContext context) {
    final spec = ScaleBarMath.pick(
      latitudeDeg: latitude,
      zoom: zoom,
      units: units,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        CustomPaint(
          size: Size(spec.pixelWidth, bracketHeight),
          painter: _ScaleBracketPainter(ink),
        ),
        const SizedBox(width: bracketToLabelGap),
        // Flexible, so a narrow slot at a large text size wraps the label
        // ("500" over "m") rather than overflowing (task 11.391).
        Flexible(
          child: Text(
            spec.label,
            style: labelStyle.copyWith(color: ink.text, shadows: ink.shadows),
          ),
        ),
      ],
    );
  }
}

/// The scale bar's bracket: a bottom line with a tick at each end, drawn
/// twice — a wider stroke in the edge color, then the line itself — so it
/// reads over a map of either brightness.
class _ScaleBracketPainter extends CustomPainter {
  const _ScaleBracketPainter(this.ink);
  final MapInk ink;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0.75, 0)
      ..lineTo(0.75, size.height - 1)
      ..lineTo(size.width - 0.75, size.height - 1)
      ..lineTo(size.width - 0.75, 0);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = ink.edge,
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = ink.text,
    );
  }

  @override
  bool shouldRepaint(_ScaleBracketPainter old) => old.ink != ink;
}

/// A north-pointing arrow that counter-rotates against the map's own rotation
/// so it always genuinely points true north. Tapping resets orientation to
/// north-up (caller wires [onTap] to [MapController.rotate]).
class MapNorthArrow extends StatelessWidget {
  const MapNorthArrow({super.key, required this.rotationDeg, required this.onTap});
  final double rotationDeg;
  final VoidCallback onTap;

  /// Task 11.391: a round see-through map button like the others (48
  /// across), so the arrow and its 13-point "N" have room at any size.
  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final color = NewLook.mapButtonIcon(brightness);
    return MapRoundButton(
      tooltip: 'Turn the map north-up',
      onPressed: onTap,
      icon: Transform.rotate(
        angle: -rotationDeg * math.pi / 180.0,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.navigation, size: 16, color: color),
            // Part of the glyph, inside a fixed circle, so it does not grow
            // with the text size — the `Icon` above it does not either (task
            // 11.315; the Record pencil's reason, task 11.139).
            Text(
              'N',
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                  fontSize: 13, height: 1.0, fontWeight: FontWeight.w800, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

/// **DECISION, Michael, 2026-09-30 — do not "fix" this toggle's legibility.**
/// Task 11.319 measured the unselected labels at 1.7–2.7 : 1 against real
/// map tiles and replaced the blurred halo below with an opaque outline.
/// **Michael rejected it: the outline hides the map, and a person already
/// knows the three options, so the labels do not need to be readable on
/// their own — the selected one is filled green.** It was put back as it
/// was. This is the second time a task has tried to make these labels more
/// legible (task 11.106 added a panel; 11.190 removed it at his request), and
/// both were unwanted. A contrast number under 4.5 : 1 here is **not** a
/// defect to file.
///
/// The Main Map's floating map-type selector (task 11.190), factored out so
/// another screen (*Take on map*, task 11.317, until task 11.395 removed it)
/// can put the same control, backed by the same
/// `selectedTileCategoryProvider`, on its own screen — one setting, changed
/// from either screen, rather than a second control that could drift from
/// this one.
///
/// **Task 11.391 (2026-12-12): standing decision 1, restored.** The switch is
/// a small pill at the top left of the map: see-through white at 14% over a
/// blur, the chosen side a full-height green pill, the labels 15 points,
/// semibold and **white**, with the blurred dark halo behind the words and
/// **no outline**.
///
/// **Why task 11.383's pictures showed a dark outline and dark labels.** Two
/// causes, both in code rather than in the pictures:
///
/// 1. This switch is the app's shared `SegmentedToggle`, and until this task
///    that widget always drew a 1.5-point border and dividers in the theme's
///    body-text color. Nothing here ever removed them; decision 1's "no
///    outline" was about the black panel and outline tasks 11.106 and 11.319
///    added, and the shared widget's own border had never been looked at.
/// 2. The unselected labels and that border share one color token, and this
///    switch turned it white **only over Terrain** — Michael's 2026-09-07
///    choice, when Terrain was the map most people saw ("dark (as before)
///    over satellite"). Satellite has been the default since, so the dark
///    state became the one in every picture.
///
/// So the labels are white over both maps now, and the shared switch has no
/// border at all (rule 4 of the new look). Two types since task 11.351
/// (Street dropped, Michael 2026-12-05).
class MapTypeToggle extends StatelessWidget {
  const MapTypeToggle({
    super.key,
    required this.category,
    required this.onChanged,
    this.savedMapShowing = false,
  });

  final TileCategory category;
  final ValueChanged<TileCategory> onChanged;

  /// **Whether the saved (downloaded) map is what is drawn** (task 11.394
  /// item 6). Michael: *"I was in a downloaded area. Probably should better
  /// indicate on the switch maptiler is displayed when in downloaded area -
  /// don't be verbose though."* A small download mark after the chosen word;
  /// no new control (the Layers sheet's switch to the online map exists).
  final bool savedMapShowing;

  /// The mark, and what a screen reader hears after the word.
  static const savedMapBadge = Icons.download_done_rounded;
  static const savedMapBadgeWords = 'saved map showing';

  /// The words, at the switch's own size. A halo copy is drawn from these too.
  static const _options = [
    (TileCategory.terrain, 'Terrain'),
    (TileCategory.satellite, 'Satellite'),
  ];

  /// The switch's width: room for "Satellite" at 15 points semibold, twice,
  /// plus the pill's insets. Fixed, so it does not stretch across the map.
  static const width = 196.0;

  @override
  Widget build(BuildContext context) {
    SegmentedToggle<TileCategory> toggle({Color? track, Color? ink}) =>
        SegmentedToggle<TileCategory>(
          height: NewLook.mapTypeSwitchHeight,
          labelSize: NewLook.mapTypeSwitchLabelSize,
          trackColor: track,
          unselectedColor: ink,
          options: _options,
          selected: category,
          onChanged: onChanged,
          selectedBadge: savedMapShowing ? savedMapBadge : null,
          selectedBadgeWords: savedMapShowing ? savedMapBadgeWords : null,
        );
    return SizedBox(
      width: width,
      child: Stack(
        children: [
          // The halo (task 11.190): a flattened, blurred dark copy of the
          // words behind the real ones, so white words read over bright
          // imagery with no panel behind them.
          Positioned.fill(
            child: IgnorePointer(
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 2.5, sigmaY: 2.5),
                child: ColorFiltered(
                  colorFilter:
                      const ColorFilter.mode(Colors.black45, BlendMode.srcIn),
                  child: toggle(track: Colors.transparent, ink: Colors.black),
                ),
              ),
            ),
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(NewLook.mapTypeSwitchHeight / 2),
            child: BackdropFilter(
              filter: NewLook.blur,
              child: toggle(
                track: NewLook.mapTypeSwitchTrack,
                ink: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
