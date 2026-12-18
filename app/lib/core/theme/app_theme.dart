// Copied from TriTrack (github not public) lib/core/theme/app_theme.dart at
// commit 90967b6 on 2026-12-17; changes: none.

import 'package:flutter/material.dart';

import 'design_tokens.dart';
import 'new_look.dart';
import '../../widgets/round_back_glyph.dart';

/// Semantic color roles beyond what [ColorScheme] models directly, e.g. the
/// map-layer and bearing-quality colors that must stay distinct from the
/// brand palette (see the design doc's "functional colors, do not rebrand"
/// table). Access via `Theme.of(context).extension<TriTrackColors>()!`.
@immutable
class TriTrackColors extends ThemeExtension<TriTrackColors> {
  const TriTrackColors({
    required this.bearingRay,
    required this.estimatedPosition,
    required this.animalFix,
    required this.bounceRed,
    required this.fairAmber,
    required this.viewshedOverlay,
    required this.compassMagneticNeedle,
    required this.compassTrueNorth,
    required this.navigationLine,
  });

  final Color bearingRay;
  final Color estimatedPosition;
  final Color animalFix;
  final Color bounceRed;
  final Color fairAmber;
  final Color viewshedOverlay;
  final Color compassMagneticNeedle;
  final Color compassTrueNorth;
  final Color navigationLine;

  static const light = TriTrackColors(
    bearingRay: DesignTokens.bearingBlueLight,
    estimatedPosition: DesignTokens.estimatedPositionBlueLight,
    animalFix: DesignTokens.animalFixGreenLight,
    bounceRed: DesignTokens.bounceRedLight,
    fairAmber: DesignTokens.fairAmberLight,
    viewshedOverlay: DesignTokens.viewshedOverlayLight,
    compassMagneticNeedle: DesignTokens.compassNeedleRedLight,
    compassTrueNorth: DesignTokens.compassTrueNorthRedLight,
    navigationLine: DesignTokens.navigationLineLight,
  );

  static const dark = TriTrackColors(
    bearingRay: DesignTokens.bearingBlueDark,
    estimatedPosition: DesignTokens.estimatedPositionBlueDark,
    animalFix: DesignTokens.animalFixGreenDark,
    bounceRed: DesignTokens.bounceRedDark,
    fairAmber: DesignTokens.fairAmberDark,
    viewshedOverlay: DesignTokens.viewshedOverlayDark,
    compassMagneticNeedle: DesignTokens.compassNeedleRedDark,
    compassTrueNorth: DesignTokens.compassTrueNorthRedDark,
    navigationLine: DesignTokens.navigationLineDark,
  );

  @override
  TriTrackColors copyWith({
    Color? bearingRay,
    Color? estimatedPosition,
    Color? animalFix,
    Color? bounceRed,
    Color? fairAmber,
    Color? viewshedOverlay,
    Color? compassMagneticNeedle,
    Color? compassTrueNorth,
    Color? navigationLine,
  }) {
    return TriTrackColors(
      bearingRay: bearingRay ?? this.bearingRay,
      estimatedPosition: estimatedPosition ?? this.estimatedPosition,
      animalFix: animalFix ?? this.animalFix,
      bounceRed: bounceRed ?? this.bounceRed,
      fairAmber: fairAmber ?? this.fairAmber,
      viewshedOverlay: viewshedOverlay ?? this.viewshedOverlay,
      compassMagneticNeedle: compassMagneticNeedle ?? this.compassMagneticNeedle,
      compassTrueNorth: compassTrueNorth ?? this.compassTrueNorth,
      navigationLine: navigationLine ?? this.navigationLine,
    );
  }

  @override
  TriTrackColors lerp(ThemeExtension<TriTrackColors>? other, double t) {
    if (other is! TriTrackColors) return this;
    return TriTrackColors(
      bearingRay: Color.lerp(bearingRay, other.bearingRay, t)!,
      estimatedPosition: Color.lerp(estimatedPosition, other.estimatedPosition, t)!,
      animalFix: Color.lerp(animalFix, other.animalFix, t)!,
      bounceRed: Color.lerp(bounceRed, other.bounceRed, t)!,
      fairAmber: Color.lerp(fairAmber, other.fairAmber, t)!,
      viewshedOverlay: Color.lerp(viewshedOverlay, other.viewshedOverlay, t)!,
      compassMagneticNeedle: Color.lerp(compassMagneticNeedle, other.compassMagneticNeedle, t)!,
      compassTrueNorth: Color.lerp(compassTrueNorth, other.compassTrueNorth, t)!,
      navigationLine: Color.lerp(navigationLine, other.navigationLine, t)!,
    );
  }
}

abstract final class AppTheme {
  static ThemeData light() => _build(brightness: Brightness.light);
  static ThemeData dark() => _build(brightness: Brightness.dark);

  static ThemeData _build({required Brightness brightness}) {
    final isDark = brightness == Brightness.dark;

    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: isDark ? DesignTokens.brandGreenDark : DesignTokens.brandGreenLight,
      onPrimary: isDark ? DesignTokens.textOnBrandDark : DesignTokens.textOnBrandLight,
      secondary: isDark ? DesignTokens.brandGreenTextDark : DesignTokens.brandGreenTextLight,
      onSecondary: isDark ? DesignTokens.textOnBrandDark : DesignTokens.textOnBrandLight,
      error: isDark ? DesignTokens.bounceRedDark : DesignTokens.bounceRedLight,
      onError: DesignTokens.textOnBrandLight,
      surface: isDark ? DesignTokens.cardBackgroundDark : DesignTokens.cardBackgroundLight,
      onSurface: isDark ? DesignTokens.primaryTextDark : DesignTokens.primaryTextLight,
      // **Task 11.200: this was absent, and absent is not neutral.** Flutter's
      // `ColorScheme.onSurfaceVariant` getter falls back to `onSurface` when it
      // is not passed, so for as long as this line did not exist every one of
      // the 83 places in `lib/` asking for the *muted* colour was handed
      // full-strength body text — including the Record screen's
      // Irregular/Malfunctioning label, which Michael asked for in so many
      // words to be "light grey by default".
      //
      // The value is not invented here: `secondaryText*` has been in
      // `DesignTokens` since the design handoff and had no caller. Measured
      // against both backgrounds this theme uses, it clears WCAG AA (4.5:1)
      // for normal text in both modes: light `#6B6B68` is 5.35:1 on the card
      // and 4.60:1 on the app background; dark `#9C9C98` is 6.19:1 and 6.69:1.
      onSurfaceVariant: isDark
          ? DesignTokens.secondaryTextDark
          : DesignTokens.secondaryTextLight,
      surfaceContainerLowest: isDark
          ? DesignTokens.appBackgroundDark
          : DesignTokens.appBackgroundLight,
      outline: isDark ? DesignTokens.borderDark : DesignTokens.borderLight,
      // **Task 11.201 — the six that were left.** Same class as
      // `onSurfaceVariant` above and found by the same guard: a member the
      // theme did not pass, silently substituted by Flutter's getter.
      //
      // `outlineVariant` was the one above the line. It fell back to
      // `onBackground` -> `onSurface`, so the Position screen's *dimmed*
      // observer badge drew its circle in the app's darkest text colour and
      // its initials on it in `onSurfaceVariant`: 1.00:1 before task 11.200,
      // 3.26:1 light and 2.46:1 dark after it. Task 11.152 chose initials
      // over a colour swap precisely so that badge would not depend on colour
      // vision, and the state it failed in is the *excluded* one — exactly
      // when somebody is asking whose bearing they took out.
      outlineVariant: isDark
          ? DesignTokens.outlineVariantDark
          : DesignTokens.outlineVariantLight,
      // The container roles. Every one of these fell back to its saturated
      // sibling, which is why the app's "error tint" banners were solid
      // bounce red and the cloud-backup notice was a solid brand-green bar.
      // Measured pairings are on the tokens themselves.
      errorContainer: isDark
          ? DesignTokens.errorContainerDark
          : DesignTokens.errorContainerLight,
      onErrorContainer: isDark
          ? DesignTokens.onErrorContainerDark
          : DesignTokens.onErrorContainerLight,
      secondaryContainer: isDark
          ? DesignTokens.secondaryContainerDark
          : DesignTokens.secondaryContainerLight,
      onSecondaryContainer: isDark
          ? DesignTokens.onSecondaryContainerDark
          : DesignTokens.onSecondaryContainerLight,
      surfaceContainerHighest: isDark
          ? DesignTokens.surfaceContainerHighestDark
          : DesignTokens.surfaceContainerHighestLight,
    );

    final textTheme = _textTheme(colorScheme);

    final theme = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: isDark
          ? DesignTokens.appBackgroundDark
          : DesignTokens.appBackgroundLight,
      textTheme: textTheme,
      extensions: [isDark ? TriTrackColors.dark : TriTrackColors.light],
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      // **Task 11.332.** A form field draws its error and helper text with an
      // ellipsis, and with these two left null that means one line. The
      // server address field's refusal is three sentences, and on the
      // 6.1-inch phone at the default text size it showed one line of them
      // ending in "…" (33% of it). Twenty is "as many as it needs": no
      // sentence this app writes under a field comes close.
      inputDecorationTheme: const InputDecorationTheme(
        errorMaxLines: formMessageMaxLines,
        helperMaxLines: formMessageMaxLines,
      ),
    );
    // **Task 11.379: one list-row style across the app** (Michael,
    // 2026-12-12: the animal and tag lists were different sizes). A row's
    // name is the theme's title size; its one line underneath, when it has
    // one, is the theme's body size in the secondary grey. The Tag Library
    // and Project Tags rows (`TagListRow`) used to set 18 points of their
    // own; they read this now, like Animals, More and every other list.
    //
    // **With Material's line heights merged in, as `Theme.of` does.** The
    // scale above carries sizes and weights only; a widget reading
    // `Theme.of(context).textTheme` gets each style's line height and letter
    // spacing from the typography's geometry, merged in at that moment. A
    // style stored in a component theme is never merged, so a first version
    // without this made every list row shorter than Material's own default
    // (a dense two-line row measured 156 logical pixels high at 2.76x text
    // before the change and 112 after it).
    final geometry = theme.typography.englishLike;
    final secondaryFill =
        isDark ? DesignTokens.secondaryFillDark : DesignTokens.secondaryFillLight;
    final faint = colorScheme.onSurface.withValues(alpha: 0.38);
    const pill = StadiumBorder();
    return theme.copyWith(
      // **Task 11.391: the new look, set once here** (standing decision 8;
      // `CLAUDE_DOCS/design/new-style/`). Every screen's buttons, cards,
      // chips, fields, sheets and dialogs read these; no screen sets its own.
      //
      // Rule 6: buttons are pills, in sentence case (the words are the
      // screens'), 13 semibold: the theme's `labelLarge`, which every button
      // reads. A green button that cannot be pressed is the
      // secondary fill with faint text.
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: pill,
          disabledBackgroundColor: secondaryFill,
          disabledForegroundColor: faint,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          shape: pill,
          elevation: 0,
          backgroundColor: colorScheme.primary,
          foregroundColor: colorScheme.onPrimary,
          disabledBackgroundColor: secondaryFill,
          disabledForegroundColor: faint,
        ),
      ),
      // Rule 3, filled not outlined: the second button on a screen is the
      // pale green pill the mock-ups draw ("Calibrate (figure 8)",
      // "Preview / Set"), not a black-outlined one.
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: pill,
          side: BorderSide.none,
          backgroundColor: colorScheme.secondaryContainer,
          foregroundColor: colorScheme.onSecondaryContainer,
          disabledBackgroundColor: secondaryFill,
          disabledForegroundColor: faint,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: pill,
          // Green *text* is the lighter green in dark mode (`secondary`),
          // since the button green itself is now the same in both modes.
          foregroundColor: colorScheme.secondary,
        ),
      ),
      // Rule 3: cards are filled, rounded 18, with no outline and no shadow.
      cardTheme: CardThemeData(
        color: colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(NewLook.cardRadius),
        ),
      ),
      // Chips: 34 tall, a pill, the secondary fill; the chosen one green
      // with white text.
      chipTheme: ChipThemeData(
        shape: pill,
        side: BorderSide.none,
        backgroundColor: secondaryFill,
        selectedColor: colorScheme.primary,
        secondarySelectedColor: colorScheme.primary,
        disabledColor: secondaryFill,
        checkmarkColor: colorScheme.onPrimary,
        showCheckmark: false,
        labelStyle: geometry.labelLarge!.copyWith(
          fontSize: NewLook.buttonTextSize,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
          color: colorScheme.onSurface,
        ),
        secondaryLabelStyle: geometry.labelLarge!.copyWith(
          fontSize: NewLook.buttonTextSize,
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
          color: colorScheme.onPrimary,
        ),
        labelPadding: const EdgeInsets.symmetric(horizontal: 6),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),
      // Text fields: the secondary fill, rounded, no outline; a green line
      // under the one being typed in, a red one under a refusal.
      inputDecorationTheme: theme.inputDecorationTheme.copyWith(
        filled: true,
        fillColor: secondaryFill,
        border: UnderlineInputBorder(
          borderSide: BorderSide.none,
          borderRadius: BorderRadius.circular(14),
        ),
        enabledBorder: UnderlineInputBorder(
          borderSide: BorderSide.none,
          borderRadius: BorderRadius.circular(14),
        ),
        disabledBorder: UnderlineInputBorder(
          borderSide: BorderSide.none,
          borderRadius: BorderRadius.circular(14),
        ),
        focusedBorder: UnderlineInputBorder(
          borderSide: BorderSide(color: colorScheme.primary, width: 2),
          borderRadius: BorderRadius.circular(14),
        ),
        errorBorder: UnderlineInputBorder(
          borderSide: BorderSide(color: colorScheme.error, width: 1.5),
          borderRadius: BorderRadius.circular(14),
        ),
        focusedErrorBorder: UnderlineInputBorder(
          borderSide: BorderSide(color: colorScheme.error, width: 2),
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      // Sheets: top corners 24, a handle 40 x 5, on the page color so the
      // cards in them read as cards.
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: isDark
            ? DesignTokens.cardBackgroundDark
            : DesignTokens.appBackgroundLight,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(DesignTokens.radiusSheet),
          ),
        ),
        dragHandleSize: DesignTokens.sheetHandleSize,
        dragHandleColor: colorScheme.outlineVariant,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(DesignTokens.radiusSheet),
        ),
      ),
      // Screen headers sit on the page with nothing behind them, title
      // centered, and a round back button (rule 7; the Log mock-up).
      appBarTheme: AppBarTheme(
        backgroundColor: theme.scaffoldBackgroundColor,
        surfaceTintColor: Colors.transparent,
        foregroundColor: colorScheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        titleTextStyle: geometry.titleLarge!.merge(theme.textTheme.titleLarge)
            .copyWith(fontWeight: FontWeight.w700),
      ),
      actionIconTheme: ActionIconThemeData(
        backButtonIconBuilder: (context) => const RoundBackGlyph(),
      ),
      // A snack bar keeps Material's placement (the mock-ups do not draw one);
      // it is dark in both modes, so its action is the lighter green in both.
      snackBarTheme: const SnackBarThemeData(
        actionTextColor: DesignTokens.brandGreenTextDark,
      ),
      // The "+": round, 64 across, green (the Map's measurement; the lists
      // with a "+" use the same).
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        shape: const CircleBorder(),
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
        elevation: 2,
        focusElevation: 2,
        hoverElevation: 3,
        highlightElevation: 3,
        sizeConstraints: const BoxConstraints.tightFor(
          width: NewLook.recordButtonSize,
          height: NewLook.recordButtonSize,
        ),
        iconSize: 30,
      ),
      switchTheme: SwitchThemeData(
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      dividerTheme: DividerThemeData(
        color: colorScheme.outline,
        space: 1,
        thickness: 1,
      ),
      // **Task 11.391: the new look, set once here** (standing decision 8;
      // `CLAUDE_DOCS/design/new-style/`). Every screen's buttons, cards,
      // chips, fields, sheets and dialogs read these; no screen sets its own.
      listTileTheme: ListTileThemeData(
        titleTextStyle: geometry.titleMedium
            ?.merge(listRowTitleStyle(theme.textTheme)),
        subtitleTextStyle: geometry.bodyMedium
            ?.merge(theme.textTheme.bodyMedium)
            .copyWith(color: colorScheme.onSurfaceVariant),
      ),
    );
  }

  /// The name on a list row (task 11.379): the theme's title size, at a
  /// weight that lets a long list be scanned without every row shouting.
  static TextStyle? listRowTitleStyle(TextTheme textTheme) =>
      textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600);

  /// How many lines a form field's error or helper text may take before it
  /// is cut — see the `inputDecorationTheme` above (task 11.332).
  static const int formMessageMaxLines = 20;

  // Type scale per the handoff: 8-10px micro-labels, 11-13px secondary/list,
  // 14-16px section headers/body, 18-20px screen titles, 24-30px key readouts.
  static TextTheme _textTheme(ColorScheme scheme) {
    final base = TextTheme(
      displaySmall: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: scheme.onSurface),
      headlineSmall: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: scheme.onSurface),
      titleLarge: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: scheme.onSurface),
      titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: scheme.onSurface),
      bodyLarge: TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: scheme.onSurface),
      bodyMedium: TextStyle(fontSize: 13, fontWeight: FontWeight.w400, color: scheme.onSurface),
      bodySmall: TextStyle(fontSize: 13, fontWeight: FontWeight.w400, color: scheme.onSurface),
      // Button text (task 11.391): semibold and unspaced, for sentence case.
      // It was extra-bold and letter-spaced, for capitals.
      labelLarge: TextStyle(fontSize: NewLook.buttonTextSize, fontWeight: FontWeight.w600),
      labelSmall: TextStyle(fontSize: 13, fontWeight: FontWeight.w400, color: scheme.onSurface),
    );
    return base;
  }
}
