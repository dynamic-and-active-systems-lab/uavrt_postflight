// Copied from TriTrack (github not public) lib/core/theme/new_look.dart at
// commit 90967b6 on 2026-12-17; changes: none.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'design_tokens.dart';

/// **The new look's measurements, set once** (task 11.391; Michael chose the
/// look on 2026-12-12, standing decision 8 in `CLAUDE.md`).
///
/// The spec is `CLAUDE_DOCS/design/new-style/README.md` and the fourteen
/// mock-ups beside it. Every number here is from that file's measurement
/// table, in points on the iPhone 6.9 (440 points wide); on a narrower
/// screen the sizes stay and the insets give. **Screens read these; no
/// screen writes its own copy of one**, which is how the floating tab bar,
/// the round map buttons and the pills stay one size everywhere.
abstract final class NewLook {
  // --- The floating tab bar (rule 1) ---

  /// The bar itself: 60 tall, 28 in from each side on the 6.9 (384 wide),
  /// fully rounded.
  static const tabBarHeight = 60.0;
  static const tabBarSideInset = 28.0;
  static const tabBarRadius = 30.0;
  static const tabBarIconSize = 21.0;

  /// **The one exception to the 13-point floor** (Michael, 2026-12-12):
  /// the tab bar's labels are 12. `small_text_floor_test.dart` names this
  /// constant as its single allowed literal under 13.
  static const tabBarLabelSize = 12.0;

  /// The bar's bottom edge, above the screen's bottom edge: 18 on a phone
  /// with a home bar, which puts it just above the home indicator.
  static const tabBarBottomGap = 18.0;

  /// The gap from the screen's bottom edge to the bar, given the system's
  /// bottom inset. On an iPhone the inset is 34 and the home indicator
  /// itself is about 13 from the bottom, so 18 clears it; an Android phone
  /// with three on-screen buttons has an inset near 48 and the bar must sit
  /// above those buttons rather than over them.
  static double tabBarBottom(double systemBottomInset) =>
      systemBottomInset > 40 ? systemBottomInset + 6 : tabBarBottomGap;

  /// How much of the screen's bottom the floating bar occupies, bar and gap.
  /// This is what a screen's content must clear, and what the shell hands
  /// down as the bottom padding of everything under the bar.
  static double tabBarFootprint(double systemBottomInset) =>
      tabBarHeight + tabBarBottom(systemBottomInset);

  /// The bar's fill: light, white at 86% with a 10-point blur behind it;
  /// dark, near-black at 80% with a 1-point white rim at 28%.
  static Color tabBarFill(Brightness b) => b == Brightness.dark
      ? const Color(0xCC1C1E1D) // (28, 30, 29) at 80%
      : const Color(0xDBFFFFFF); // white at 86%
  static Color? tabBarRim(Brightness b) =>
      b == Brightness.dark ? const Color(0x47FFFFFF) : null; // 28%
  static const double backgroundBlur = 10;

  /// The shadow every floating control casts: 0 x 2, 8 blur, black at 30%.
  static const floatingShadow = [
    BoxShadow(color: Color(0x4D000000), offset: Offset(0, 2), blurRadius: 8),
  ];

  // --- Controls on a map (rule 2) ---

  /// Round map buttons: 48 across, 10 apart, icons 24.
  static const mapButtonSize = 48.0;
  static const mapButtonGap = 10.0;
  static const mapButtonIconSize = 24.0;

  /// The first map button and the map-type pill sit this far below the
  /// status bar (68 from the top on the 6.9, whose status bar is 62).
  static const mapControlsBelowStatusBar = 6.0;

  /// The right and left insets of the controls on a map.
  static const mapControlInset = 12.0;

  static Color mapButtonFill(Brightness b) => b == Brightness.dark
      ? const Color(0xC7202221) // (32, 34, 33) at 78%
      : const Color(0xDBFFFFFF); // white at 86%
  static Color? mapButtonRim(Brightness b) =>
      b == Brightness.dark ? const Color(0x59FFFFFF) : null; // 35%
  static Color mapButtonIcon(Brightness b) => b == Brightness.dark
      ? DesignTokens.primaryTextDark
      : DesignTokens.primaryTextLight;

  /// The map-type switch: a pill 38 tall, see-through white at 14% with a
  /// blur; the chosen side a full-height green pill; labels 15, semibold,
  /// **white** (standing decision 1: white unselected labels, a halo, no
  /// outline).
  static const mapTypeSwitchHeight = 38.0;
  static const mapTypeSwitchTrack = Color(0x24FFFFFF);
  static const mapTypeSwitchLabelSize = 15.0;

  /// The fade behind the clock: 130 tall, black at 62% at the top, 28% at
  /// mid-height, clear at the bottom. Drawn on every edge-to-edge map.
  static const topFadeHeight = 130.0;
  static const topFade = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x9E000000), Color(0x47000000), Color(0x00000000)],
    stops: [0, 0.5, 1],
  );

  /// The same fade, upside down and fainter, under the floating tab bar on a
  /// map, so the bar reads against any imagery.
  static const bottomFadeHeight = 110.0;
  static const bottomFade = LinearGradient(
    begin: Alignment.bottomCenter,
    end: Alignment.topCenter,
    colors: [Color(0x66000000), Color(0x00000000)],
  );

  /// The scale-and-position pill at the bottom left: about 28 tall, corner
  /// radius 16, the tab bar's fill, text 13.
  static const mapReadoutPillRadius = 16.0;
  static const mapReadoutTextSize = 13.0;

  /// The map credit: one line under that pill, 13, white with a dark shadow,
  /// no box (the spec; Michael: "the map credit stays at 13").
  static const mapCreditSize = 13.0;
  static const mapCreditShadow = [
    Shadow(color: Color(0xCC000000), blurRadius: 3),
    Shadow(color: Color(0x99000000), blurRadius: 1),
  ];

  /// The "+" on the Map: round, 64 across, green, **centered** just above the
  /// credit line (task 11.401; Michael, 2026-12-13: a thumb holding it for a
  /// sweep rests in the middle of the screen).
  static const recordButtonSize = 64.0;

  // --- Cards, fills, switches, chips, buttons, sheets (rules 3, 4, 6) ---

  static const cardRadius = DesignTokens.radiusCard;

  /// Pill switches: the track 40 to 44 tall in the secondary fill, the
  /// chosen thumb green with white text.
  static const pillSwitchHeight = 44.0;
  static const pillSwitchThumbInset = 3.0;

  /// Chips: 34 tall, a pill.
  static const chipHeight = 34.0;

  /// A screen's main action: full width less 16 each side, 50 tall, a pill,
  /// green, 17 semibold.
  static const mainButtonHeight = 50.0;
  static const mainButtonSideInset = 16.0;
  static const mainButtonTextSize = 17.0;

  /// Ordinary buttons' text: 13, semibold, in sentence case. The spec sizes
  /// only a screen's main button (17). 14 and 15 were tried and pushed
  /// existing rows past their width at the larger text sizes (Setup's two
  /// half-width buttons broke a word in half; a deleted project's Restore
  /// button took its whole row), so ordinary buttons keep the size they had,
  /// and only their case and weight change.
  static const buttonTextSize = 13.0;

  /// The round back button (rule 7): 40 across, the secondary fill.
  static const backButtonSize = 40.0;

  /// The glass blur behind see-through controls.
  static ui.ImageFilter get blur =>
      ui.ImageFilter.blur(sigmaX: backgroundBlur, sigmaY: backgroundBlur);
}
