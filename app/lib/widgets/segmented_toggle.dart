// Copied from TriTrack (github not public) lib/widgets/segmented_toggle.dart
// at commit 90967b6 on 2026-12-17; changes: none.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme/new_look.dart';

/// The app's one either-or control — the pill switch (task 11.391, rule 4
/// of the new look): a fully rounded track in the secondary fill, and the
/// chosen option a green pill inside it with white text. Every either-or
/// choice in the app is this widget: the map type, the record type, Point /
/// Range / Map, Log / Team, USGS / Esri, Meters / Feet. Never a dropdown, per
/// the design doc's interaction rules.
///
/// It was a bordered row with a 1.5-point outline and dividers (tasks 11.203,
/// 11.274), which is what gave the map-type switch an outline nobody asked
/// for: standing decision 1 says that switch has none.
class SegmentedToggle<T> extends StatelessWidget {
  const SegmentedToggle({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.height = 40,
    this.iconFor,
    this.trackColor,
    this.unselectedColor,
    this.labelSize = 15,
    this.selectedBadge,
    this.selectedBadgeWords,
  });

  final List<(T value, String label)> options;
  final T selected;
  final ValueChanged<T> onChanged;
  final double height;

  /// **Optional: draw each segment as an icon instead of its word** (task
  /// 11.197). Michael, having used the Record screen in the field: *"the
  /// record type selector looks crowded with text all the way up to the
  /// vertical separator lines."*
  ///
  /// **The selected segment keeps its word; the others show only their
  /// icon.** That is the whole of the compromise, and it is deliberate.
  /// `CLAUDE.md`'s rule is that a colour never carries a meaning on its own
  /// — a filled green segment with a wordless glyph in it would be exactly
  /// that, on the one control in this app that decides *what kind of record
  /// gets written*. Getting it wrong is a wrong row in somebody's data, not
  /// a wrong-looking screen. Keeping the word on the selected segment costs
  /// one short label and answers *what am I recording right now* without
  /// anybody having to learn five glyphs first; the unselected four give
  /// back the width, and a person finds out what they are by pressing one,
  /// which is the exploration the same rule licences.
  ///
  /// **Every segment carries its word as a `Semantics` label either way**,
  /// so a screen reader is told the same five things whether or not the ink
  /// is there. That is not optional: an icon-only control is silent to a
  /// screen reader unless somebody says the word for it.
  final IconData Function(T value)? iconFor;

  /// The track's fill; the theme's secondary fill unless given. The map-type
  /// switch passes a see-through white (standing decision 1).
  final Color? trackColor;

  /// The unchosen options' ink; the body text color unless given. The
  /// map-type switch passes white (standing decision 1).
  final Color? unselectedColor;

  /// The words' size: 15, semibold (the map-type switch's measurement).
  final double labelSize;

  /// **A small glyph after the chosen side's word** (task 11.394 item 6): the
  /// map-type switch draws a download mark there while the saved map is what
  /// is drawn. [selectedBadgeWords] is what a screen reader hears after the
  /// word, because a glyph alone is silent to one.
  final IconData? selectedBadge;
  final String? selectedBadgeWords;

  /// The gap between the track's edge and the chosen pill.
  static const double thumbInset = NewLook.pillSwitchThumbInset;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final index = options.indexWhere((o) => o.$1 == selected);
    final n = options.length;
    return Container(
      height: height,
      padding: const EdgeInsets.all(thumbInset),
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        color: trackColor ?? scheme.surfaceContainerHighest,
      ),
      child: Stack(
        children: [
          // The chosen pill, sliding under the row of words.
          if (index >= 0)
            AnimatedAlign(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              alignment: Alignment(n == 1 ? 0 : -1 + 2 * index / (n - 1), 0),
              child: FractionallySizedBox(
                widthFactor: 1 / n,
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    shape: const StadiumBorder(),
                    color: scheme.primary,
                  ),
                ),
              ),
            ),
          Row(
            children: [
              for (var i = 0; i < n; i++)
                Expanded(
                  child: _Segment(
                    // **A stable handle for each segment, because a segment
                    // showing only an icon has no text to find** (task
                    // 11.197). Derived from the option's own word rather than
                    // written out again, so a rename moves both.
                    key: ValueKey('segment:${options[i].$2}'),
                    label: options[i].$2,
                    icon: iconFor?.call(options[i].$1),
                    isActive: options[i].$1 == selected,
                    unselectedColor: unselectedColor ?? scheme.onSurface,
                    labelSize: labelSize,
                    badge: options[i].$1 == selected ? selectedBadge : null,
                    badgeWords: selectedBadgeWords,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onChanged(options[i].$1);
                    },
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    super.key,
    required this.label,
    required this.icon,
    required this.isActive,
    required this.unselectedColor,
    required this.labelSize,
    required this.onTap,
    this.badge,
    this.badgeWords,
  });

  final IconData? badge;
  final String? badgeWords;
  final String label;
  final IconData? icon;
  final bool isActive;
  final Color unselectedColor;
  final double labelSize;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = isActive ? scheme.onPrimary : unselectedColor;
    return Semantics(
      button: true,
      selected: isActive,
      // **The word, always** — including on the four segments that are
      // showing nothing but a glyph. `ExcludeSemantics` below drops the
      // painted label so that a segment reads once rather than twice; on an
      // icon-only segment there is nothing under it to read at all, and
      // without this the control would be silent.
      label: badge != null && badgeWords != null ? '$label, $badgeWords' : label,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            // Scale down rather than ellipsize. A five-option control (the
            // Record screen's, once task 11.33 added Truth) leaves each
            // segment about 70dp on a phone, which clipped "Directional" to
            // "Direct…" — a segment whose label cannot be read is not a
            // choice. Nothing changes where the label already fits.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: icon == null
                  ? (badge == null
                      ? _text(fg)
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _text(fg),
                            const SizedBox(width: 4),
                            Icon(badge, size: labelSize - 1, color: fg),
                          ],
                        ))
                  : (isActive
                      // Icon and word, on the segment whose answer is
                      // currently being written. `MainAxisSize.min` so
                      // `FittedBox` still scales the pair down rather than
                      // letting it clip.
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(icon, size: 18, color: fg),
                            const SizedBox(width: 5),
                            _text(fg),
                          ],
                        )
                      : Icon(icon, size: 20, color: fg)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _text(Color fg) => Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: labelSize,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      );
}
