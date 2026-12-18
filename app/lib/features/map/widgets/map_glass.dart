// Copied from TriTrack (github not public)
// lib/features/map/widgets/map_glass.dart at commit 90967b6 on 2026-12-17;
// changes: none.

import 'package:flutter/material.dart';

import '../../../core/theme/new_look.dart';

/// **Controls on a map are round see-through buttons and pills** (task
/// 11.391, rule 2 of the new look). One shape, drawn here, for the Map, the
/// Position map and the Offline Data Map (and *Take on map*, until task
/// 11.395), so the maps cannot carry a button style each. Every number is [NewLook]'s.

/// A round button on a map: 48 across, a 24-point icon, light white at 86%
/// or dark grey at 78% with a faint rim, over a blur of the map. When
/// [active] it fills green with a white icon, the app's one accent.
///
/// Labelled by its [tooltip], which is also its screen-reader label (the
/// task 11.94/11.101 exemption these buttons have always carried: each is a
/// non-destructive, reversible toggle, and words beside them are the
/// crowding tasks 11.109 and 11.133 removed).
class MapRoundButton extends StatelessWidget {
  const MapRoundButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
  });

  final Widget icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final scheme = Theme.of(context).colorScheme;
    final rim = NewLook.mapButtonRim(brightness);
    final ink = active ? scheme.onPrimary : NewLook.mapButtonIcon(brightness);
    return Container(
      width: NewLook.mapButtonSize,
      height: NewLook.mapButtonSize,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: NewLook.floatingShadow,
      ),
      child: ClipOval(
        child: BackdropFilter(
          filter: NewLook.blur,
          child: Material(
            color: active ? scheme.primary : NewLook.mapButtonFill(brightness),
            shape: CircleBorder(
              side: rim == null || active
                  ? BorderSide.none
                  : BorderSide(color: rim, width: 1),
            ),
            child: IconButton(
              tooltip: tooltip,
              onPressed: onPressed,
              iconSize: NewLook.mapButtonIconSize,
              color: ink,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(
                width: NewLook.mapButtonSize,
                height: NewLook.mapButtonSize,
              ),
              icon: IconTheme.merge(
                data: IconThemeData(color: ink, size: NewLook.mapButtonIconSize),
                child: icon,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A see-through pill on a map — the tab bar's fill over a blur — holding a
/// readout or a short row of words: the scale and position at the bottom
/// left, a notice, a chosen-animal picker.
class MapGlassPill extends StatelessWidget {
  const MapGlassPill({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
    this.radius = NewLook.mapReadoutPillRadius,
    this.fill,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  /// Overrides the fill (the map-type switch's see-through white).
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final rim = NewLook.tabBarRim(brightness);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: fill == null ? NewLook.floatingShadow : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: NewLook.blur,
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: fill ?? NewLook.tabBarFill(brightness),
              borderRadius: BorderRadius.circular(radius),
              border: rim == null || fill != null
                  ? null
                  : Border.all(color: rim, width: 1),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// The dark fade behind the clock on an edge-to-edge map: 130 tall, black at
/// 62% at the top, 28% half way, clear at the bottom. It takes no touches.
class MapTopFade extends StatelessWidget {
  const MapTopFade({super.key});

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return IgnorePointer(
      child: Container(
        height: top > 0 ? NewLook.topFadeHeight : NewLook.topFadeHeight / 2,
        decoration: const BoxDecoration(gradient: NewLook.topFade),
      ),
    );
  }
}

/// The faint fade under the floating tab bar on a map, so the bar reads over
/// any imagery. It takes no touches.
class MapBottomFade extends StatelessWidget {
  const MapBottomFade({super.key});

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Container(
          height: NewLook.bottomFadeHeight,
          decoration: const BoxDecoration(gradient: NewLook.bottomFade),
        ),
      );
}
